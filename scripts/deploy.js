const hre = require("hardhat");
require("dotenv").config();

const USDC = {
  84532: "0x036CbD53842c5426634e7929541eC2318f3dCF7e", // Base Sepolia
  8453:  "0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913", // Base Mainnet
};

async function main() {
  const { ethers, network } = hre;
  const chainId = Number((await ethers.provider.getNetwork()).chainId);

  console.log(`\nDeploying ApexEscrow`);
  console.log(`    Network:   ${network.name} (chainId ${chainId})`);

  const relayerAddress = process.env.RELAYER_ADDRESS;
  const feeRecipient = process.env.FEE_RECIPIENT;
  const feeBps = Number(process.env.FEE_BPS ?? "500");
  const usdcAddress = USDC[chainId];

  if (!relayerAddress) throw new Error("RELAYER_ADDRESS not set in .env");
  if (!feeRecipient) throw new Error("FEE_RECIPIENT not set in .env");
  if (!usdcAddress) throw new Error(`No USDC address for chainId ${chainId}`);
  if (feeBps > 1500) throw new Error("FEE_BPS too high (max 1500 = 15%)");

  const [deployer] = await ethers.getSigners();
  const balance = await ethers.provider.getBalance(deployer.address);

  console.log(`Deployer: ${deployer.address}`);
  console.log(`Balance: ${ethers.formatEther(balance)} ETH`);
  console.log(`Relayer: ${relayerAddress}`);
  console.log(`Fee recip: ${feeRecipient}`);
  console.log(`Fee: ${feeBps} bps (${feeBps / 100}%)`);
  console.log(`USDC: ${usdcAddress}`);

  if (balance === 0n) throw new Error("Deployer has 0 ETH — get testnet ETH from the faucet first");

  console.log(`\n Deploying...`);
  const Factory = await ethers.getContractFactory("ApexEscrow");
  const contract = await Factory.deploy(usdcAddress, relayerAddress, feeRecipient, feeBps);
  await contract.waitForDeployment();
  const address = await contract.getAddress();

  console.log(`\nApexEscrow deployed!`);
  console.log(` Address: ${address}`);
  console.log(` Tx hash: ${contract.deploymentTransaction()?.hash}`);

  console.log(`\nUpdate these files:\n`);
  console.log(`apex zip/.env →  VITE_ESCROW_ADDRESS_SEPOLIA=${address}`);
  console.log(`relayer/.env →  ESCROW_ADDRESS=${address}\n`);
}

main().catch(err => {
  console.error("\nDeploy failed:", err.message);
  process.exit(1);
});