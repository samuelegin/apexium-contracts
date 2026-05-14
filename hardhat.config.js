require("@nomicfoundation/hardhat-ethers");
require("dotenv").config();

const DEPLOYER_KEY = process.env.DEPLOYER_PRIVATE_KEY ?? "0".repeat(64);

module.exports = {
  solidity: {
    version: "0.8.24",
    settings: {
      optimizer: { enabled: true, runs: 200 },
    },
  },

  paths: {
    sources:   "./contracts",
    cache:     "./cache",
    artifacts: "./artifacts",
  },

  networks: {
    base_sepolia: {
      url:      "https://sepolia.base.org",
      chainId:  84532,
      accounts: [`0x${DEPLOYER_KEY}`],
    },
    base_mainnet: {
      url:      "https://mainnet.base.org",
      chainId:  8453,
      accounts: [`0x${DEPLOYER_KEY}`],
    },
  },

  etherscan: {
    apiKey: {
      base_sepolia: process.env.BASESCAN_API_KEY ?? "",
      base_mainnet: process.env.BASESCAN_API_KEY ?? "",
    },
    customChains: [
      {
        network: "base_sepolia",
        chainId: 84532,
        urls: {
          apiURL:     "https://api-sepolia.basescan.org/api",
          browserURL: "https://sepolia.basescan.org",
        },
      },
    ],
  },
};