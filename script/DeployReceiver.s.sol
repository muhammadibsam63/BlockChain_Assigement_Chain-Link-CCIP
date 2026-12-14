// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Script, console } from "forge-std/Script.sol";
import { CCIPManager } from "../src/CCIPManager.sol";
import { CCIPReceiver } from "../src/CCIPReceiver.sol";

/// @notice Deploys CCIPManager (unless MANAGER_ADDRESS is set) + CCIPReceiver
///         on the destination chain.
/// @dev Required env: CCIP_ROUTER, LINK_TOKEN for the destination chain.
///        forge script script/DeployReceiver.s.sol --rpc-url ethereum_sepolia \
///            --account deployer --broadcast
contract DeployReceiver is Script {
    function run() external returns (CCIPManager manager, CCIPReceiver receiver) {
        address router = vm.envAddress("CCIP_ROUTER");
        address linkToken = vm.envAddress("LINK_TOKEN");
        address existingManager = vm.envOr("MANAGER_ADDRESS", address(0));

        vm.startBroadcast();
        manager = existingManager == address(0) ? new CCIPManager(router, linkToken) : CCIPManager(existingManager);
        receiver = new CCIPReceiver(router, address(manager));
        vm.stopBroadcast();

        console.log("CCIPManager: ", address(manager));
        console.log("CCIPReceiver:", address(receiver));
    }
}
