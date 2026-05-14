// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title  ApexEscrow
 * @notice Job USDC escrow on Base. Supports both solo jobber release and pod split release.
 */

interface IERC20 {
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function transfer(address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

contract ApexEscrow {
    enum Status { EMPTY, FUNDED, RELEASED, REFUNDED }

    struct Job {
        address employer;
        address jobber;
        uint256 amount;
        Status  status;
        bool jobTaken;
    }

    IERC20  public immutable usdc;
    address public immutable relayer;
    address public owner;
    address public feeRecipient;
    uint256 public feeBps;

    uint256 private constant MAX_FEE_BPS  = 1500;
    uint256 private constant MAX_MEMBERS  = 10;
    uint256 private _reentrancyLock;

    mapping(bytes32 => Job) public jobs;

    event JobFunded  (bytes32 indexed jobId, address indexed employer, address indexed jobber, uint256 amount);
    event JobAccepted (bytes32 indexed jobId, address indexed jobber);
    event JobReleased (bytes32 indexed jobId, address indexed jobber,   uint256 net, uint256 fee);
    event JobReleasedPod (bytes32 indexed jobId, uint256 memberCount,                  uint256 fee);
    event JobRefunded (bytes32 indexed jobId, address indexed employer, uint256 amount);
    event FeeUpdated (address feeRecipient, uint256 feeBps);

    error NotRelayer();
    error NotOwner();
    error NotEmployer();
    error AlreadyFunded();
    error NotFunded();
    error ZeroAmount();
    error ZeroAddress();
    error TransferFailed();
    error JobAlreadyTaken();
    error JobNotTaken();
    error FeeTooHigh();
    error BadSplitArgs();
    error SharesNot100(); 
    error TooManyMembers();
    error Reentrant();

    modifier onlyRelayer() {
        if (msg.sender != relayer) revert NotRelayer();
        _;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier nonReentrant() {
        if (_reentrancyLock == 2) revert Reentrant();
        _reentrancyLock = 2;
        _;
        _reentrancyLock = 1;
    }

    constructor(
        address _usdc,
        address _relayer,
        address _feeRecipient,
        uint256 _feeBps
    ) {
        if (_usdc == address(0)) revert ZeroAddress();
        if (_relayer == address(0)) revert ZeroAddress();
        if (_feeRecipient == address(0)) revert ZeroAddress();
        if (_feeBps > MAX_FEE_BPS) revert FeeTooHigh();

        usdc = IERC20(_usdc);
        relayer = _relayer;
        owner = msg.sender;
        feeRecipient = _feeRecipient;
        feeBps = _feeBps;
        _reentrancyLock = 1;
    }

    function setFee(address _feeRecipient, uint256 _feeBps) external onlyOwner {
        if (_feeRecipient == address(0)) revert ZeroAddress();
        if (_feeBps > MAX_FEE_BPS) revert FeeTooHigh();
        feeRecipient = _feeRecipient;
        feeBps = _feeBps;
        emit FeeUpdated(_feeRecipient, _feeBps);
    }

    function fundJob(bytes32 jobId, address jobber, uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();
        Job storage job = jobs[jobId];
        if (job.status == Status.FUNDED) revert AlreadyFunded();

        job.employer = msg.sender;
        job.jobber = jobber;
        job.amount = amount;
        job.status = Status.FUNDED;
        job.jobTaken = false;

        bool ok = usdc.transferFrom(msg.sender, address(this), amount);
        if (!ok) revert TransferFailed();

        emit JobFunded(jobId, msg.sender, jobber, amount);
    }

    function cancelJob(bytes32 jobId) external nonReentrant {
        Job storage job = jobs[jobId];
        if (job.employer != msg.sender) revert NotEmployer();
        if (job.status != Status.FUNDED) revert NotFunded();
        if (job.jobTaken) revert JobAlreadyTaken();

        uint256 amount = job.amount;
        address employer = job.employer;

        job.status = Status.REFUNDED;
        job.amount = 0;

        bool ok = usdc.transfer(employer, amount);
        if (!ok) revert TransferFailed();

        emit JobRefunded(jobId, employer, amount);
    }

    function acceptJob(bytes32 jobId, address jobberAddress) external onlyRelayer {
        Job storage job = jobs[jobId];
        if (job.status  != Status.FUNDED) revert NotFunded();
        if (job.jobTaken) revert JobNotTaken();

        job.jobber = jobberAddress;
        job.jobTaken = true;

        emit JobAccepted(jobId, jobberAddress);
    }

    function release(bytes32 jobId) external onlyRelayer nonReentrant {
        Job storage job = jobs[jobId];
        if (job.status != Status.FUNDED) revert NotFunded();
        if (job.jobber == address(0)) revert ZeroAddress();

        uint256 gross  = job.amount;
        address jobber = job.jobber;

        job.status = Status.RELEASED;
        job.amount = 0;

        (uint256 net, uint256 fee) = _splitFee(gross);

        if (fee > 0) {
            bool fok = usdc.transfer(feeRecipient, fee);
            if (!fok) revert TransferFailed();
        }
        bool ok = usdc.transfer(jobber, net);
        if (!ok) revert TransferFailed();

        emit JobReleased(jobId, jobber, net, fee);
    }

    function releasePod(
        bytes32 jobId,
        address[] calldata recipients,
        uint256[] calldata shares
    ) external onlyRelayer nonReentrant {
        if (recipients.length == 0) revert BadSplitArgs();
        if (recipients.length != shares.length) revert BadSplitArgs();
        if (recipients.length > MAX_MEMBERS) revert TooManyMembers();

        Job storage job = jobs[jobId];
        if (job.status != Status.FUNDED) revert NotFunded();

        uint256 total = 0;
        for (uint256 i = 0; i < shares.length; i++) {
            if (recipients[i] == address(0)) revert ZeroAddress();
            total += shares[i];
        }
        if (total != 100) revert SharesNot100();

        uint256 gross = job.amount;
        job.status = Status.RELEASED;
        job.amount = 0;

        (uint256 net, uint256 fee) = _splitFee(gross);

        if (fee > 0) {
            bool fok = usdc.transfer(feeRecipient, fee);
            if (!fok) revert TransferFailed();
        }

        uint256 distributed = 0;
        for (uint256 i = 0; i < recipients.length; i++) {
            uint256 payout = (i == recipients.length - 1)
                ? net - distributed
                : (net * shares[i]) / 100;
            distributed += payout;
            bool ok = usdc.transfer(recipients[i], payout);
            if (!ok) revert TransferFailed();
        }

        emit JobReleasedPod(jobId, recipients.length, fee);
    }

    function refund(bytes32 jobId) external onlyRelayer nonReentrant {
        Job storage job = jobs[jobId];
        if (job.status != Status.FUNDED) revert NotFunded();

        uint256 amount = job.amount;
        address employer = job.employer;

        job.status = Status.REFUNDED;
        job.amount = 0;

        bool ok = usdc.transfer(employer, amount);
        if (!ok) revert TransferFailed();

        emit JobRefunded(jobId, employer, amount);
    }

    function getJob(bytes32 jobId)    external view returns (Job memory)  { return jobs[jobId]; }
    function jobStatus(bytes32 jobId) external view returns (Status) { return jobs[jobId].status; }
    function isJobTaken(bytes32 jobId) external view returns (bool) { return jobs[jobId].jobTaken; }

    function previewFee(uint256 gross) external view returns (uint256 net, uint256 fee) {
        return _splitFee(gross);
    }

    function _splitFee(uint256 gross) internal view returns (uint256 net, uint256 fee) {
        fee = (gross * feeBps) / 10_000;
        net = gross - fee;
    }
}