# OnChainLabFactory ABI

**Network:** Base Sepolia (`84532`)  
**Address:** `0xd629FE2310b4309a212495F10A47f8436dcEfD90`  
**Kind:** Deployed contract  
**Source:** `script/Lab/DeployOnChainLab_v0.1.0.s.sol` at commit `ca9817e`

## Description

Entry point for account creation. Use this contract to: create token-bound accounts (`createAccount` / `mintAndCreateAccount`), resolve tokenId → account address (`accountOfToken`, `accountsOfTokens`), resolve tokenId → oclId (`oclIdOfToken`, `oclIdsOfTokens`), and bootstrap system topology via `getDerivationConfigDetails()`. Listen to `AccountProvisioned` events for an account-creation feed.

## ABI

```json
[
  {
    "type": "constructor",
    "inputs": [
      {
        "name": "_erc6551Registry",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "_erc7484registry",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "_labNftContract",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "_moleculeRegistryAttestor",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "_entryPoint",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "_rootValidator",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "_beaconOwner",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "_factoryConfigurator",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "BEACON",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "ERC7484_REGISTRY",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "FACTORY_CONFIGURATOR",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "IMPLEMENTATION",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "MOLECULE_REGISTRY_ATTESTOR",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "ROUTER",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "accountOfToken",
    "inputs": [
      {
        "name": "tokenId",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "account",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "accountsOfTokens",
    "inputs": [
      {
        "name": "tokenIds",
        "type": "uint256[]",
        "internalType": "uint256[]"
      }
    ],
    "outputs": [
      {
        "name": "accounts",
        "type": "address[]",
        "internalType": "address[]"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "createAccount",
    "inputs": [
      {
        "name": "tokenId",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "derivationConfig",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "address",
        "internalType": "contract IOclDerivationConfig"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "getDerivationConfigDetails",
    "inputs": [],
    "outputs": [
      {
        "name": "registry",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "router",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "labNft",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "canonicalChainId",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "initializeAccount",
    "inputs": [
      {
        "name": "tokenId",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "mintAndCreateAccount",
    "inputs": [
      {
        "name": "to",
        "type": "address",
        "internalType": "address"
      }
    ],
    "outputs": [
      {
        "name": "account",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "tokenId",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "payable"
  },
  {
    "type": "function",
    "name": "oclIdOfToken",
    "inputs": [
      {
        "name": "tokenId",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "bytes32",
        "internalType": "bytes32"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "oclIdsOfTokens",
    "inputs": [
      {
        "name": "tokenIds",
        "type": "uint256[]",
        "internalType": "uint256[]"
      }
    ],
    "outputs": [
      {
        "name": "ids",
        "type": "bytes32[]",
        "internalType": "bytes32[]"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "setDerivationConfig",
    "inputs": [
      {
        "name": "newConfig",
        "type": "address",
        "internalType": "address"
      }
    ],
    "outputs": [],
    "stateMutability": "nonpayable"
  },
  {
    "type": "event",
    "name": "AccountProvisioned",
    "inputs": [
      {
        "name": "tokenId",
        "type": "uint256",
        "indexed": true,
        "internalType": "uint256"
      },
      {
        "name": "account",
        "type": "address",
        "indexed": true,
        "internalType": "address"
      },
      {
        "name": "initiator",
        "type": "address",
        "indexed": true,
        "internalType": "address"
      },
      {
        "name": "mintedInSameTx",
        "type": "bool",
        "indexed": false,
        "internalType": "bool"
      }
    ],
    "anonymous": false
  },
  {
    "type": "event",
    "name": "DerivationConfigBound",
    "inputs": [
      {
        "name": "config",
        "type": "address",
        "indexed": true,
        "internalType": "address"
      },
      {
        "name": "configurator",
        "type": "address",
        "indexed": true,
        "internalType": "address"
      }
    ],
    "anonymous": false
  },
  {
    "type": "error",
    "name": "DerivationConfigAlreadySet",
    "inputs": []
  },
  {
    "type": "error",
    "name": "DerivationConfigLabNftPointerMismatch",
    "inputs": [
      {
        "name": "expectedConfig",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "actualConfig",
        "type": "address",
        "internalType": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "DerivationConfigNotSet",
    "inputs": []
  },
  {
    "type": "error",
    "name": "DerivationConfigRouterMismatch",
    "inputs": [
      {
        "name": "expectedRouter",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "actualRouter",
        "type": "address",
        "internalType": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "EntryPointNotDeployed",
    "inputs": []
  },
  {
    "type": "error",
    "name": "FactoryNotAuthorizedByDerivationConfig",
    "inputs": [
      {
        "name": "expectedFactory",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "actualFactory",
        "type": "address",
        "internalType": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "ImplementationNotDeployed",
    "inputs": []
  },
  {
    "type": "error",
    "name": "InitializeError",
    "inputs": []
  },
  {
    "type": "error",
    "name": "InvalidBeaconOwner",
    "inputs": []
  },
  {
    "type": "error",
    "name": "InvalidFactoryConfigurator",
    "inputs": []
  },
  {
    "type": "error",
    "name": "OclIdMismatch",
    "inputs": [
      {
        "name": "expected",
        "type": "bytes32",
        "internalType": "bytes32"
      },
      {
        "name": "actual",
        "type": "bytes32",
        "internalType": "bytes32"
      }
    ]
  },
  {
    "type": "error",
    "name": "RegistryNotDeployed",
    "inputs": []
  },
  {
    "type": "error",
    "name": "RouterNotDeployed",
    "inputs": []
  },
  {
    "type": "error",
    "name": "TokenIdTooLarge",
    "inputs": [
      {
        "name": "tokenId",
        "type": "uint256",
        "internalType": "uint256"
      }
    ]
  },
  {
    "type": "error",
    "name": "UnauthorizedCreateAccountCaller",
    "inputs": [
      {
        "name": "tokenOwner",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "caller",
        "type": "address",
        "internalType": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "UnauthorizedFactoryConfigurator",
    "inputs": [
      {
        "name": "expectedConfigurator",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "caller",
        "type": "address",
        "internalType": "address"
      }
    ]
  },
  {
    "type": "error",
    "name": "ZeroAddressOclId",
    "inputs": []
  }
]

```
