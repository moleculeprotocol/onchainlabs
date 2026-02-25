# Consolidated Backlog and Notes

- No role-based access control (RBAC) is implemented.
- Test coverage is not sufficient for confidence; several functions lack unit tests and there are no invariant/fuzz tests.
- No taint analysis has been conducted.
- The EntryPoint address is hardcoded; verify the correct address per deployment network.
- Router upgradeability: the current beacon pattern upgrades all labs at once; we need to decide if the router should be upgradeable and whether that model is acceptable.
- Module registry semantics: current design is an attestation registry (not strictly a module registry); communicate with Product and reassess if this fits the target architecture.
- Execution complexity: multiple `execute` overloads increase cognitive load; may need to rethink this.
- IAccountExecute's `executeUserOp` is not implemented (not required by ERC-4337); ivenstigate fully if needed (doesn't seem to be) and consider adding for tooling compatibility and centralised execution policy.
- Missing execution mode: `BATCH_CALL` in `executeFromExecutor` is not implemented due to time constraits
- Missing account functions: `invalidateNonce()` is not implemented.
- Root validator behavior: decide whether `changeRootValidator` or uninstalling the root validator should be allowed; consider hardcoding to reduce gas.
- Factory should only support upgradeable OCLs; current dual-mode exists only for gas/feature comparison.
- Deployment scripts: only target Sepolia; use a single key for all contracts; script helpers should be split into their own file; scripts lack tests.
- Define all required EOAs, responsibilities and security profiles for deployment (e.g., `beaconOwner` upgrades all labs via `OnChainLabBeacon.upgradeTo`).
- Consider a new ERC based on the BeaconRouter pattern to support minimal proxies.
- Reduce architectural complexity where possible.
