// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Script, console } from "forge-std/Script.sol";
import { CCIPManager } from "../src/CCIPManager.sol";
import { CCIPSender } from "../src/CCIPSender.sol";

/// @notice Deploys CCIPManager (unless MANAGER_ADDRESS is set) + CCIPSender
///         on the source chain.
/// @dev Required env: CCIP_ROUTER, LINK_TOKEN (see .env.example for the
///      verified Sepolia/Fuji values). Optional env: MANAGER_ADDRESS.
///      Sign with a Foundry keystore account, never a key in the repo:
///        cast wallet import deployer --interactive
///        forge script script/DeploySender.s.sol --rpc-url avalanche_fuji \
///            --account deployer --broadcast
contract DeploySender is Script {
    function run() external returns (CCIPManager manager, CCIPSender sender) {
        address router = vm.envAddress("CCIP_ROUTER");
        address linkToken = vm.envAddress("LINK_TOKEN");
        address existingManager = vm.envOr("MANAGER_ADDRESS", address(0));

        vm.startBroadcast();
        manager = existingManager == address(0) ? new CCIPManager(router, linkToken) : CCIPManager(existingManager);
        sender = new CCIPSender(address(manager));
        vm.stopBroadcast();

        console.log("CCIPManager:", address(manager));
        console.log("CCIPSender: ", address(sender));
    }
}
