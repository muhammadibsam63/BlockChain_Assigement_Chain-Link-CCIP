// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Script, console } from "forge-std/Script.sol";
import { CCIPManager } from "../src/CCIPManager.sol";

/// @notice Applies allowlist configuration to a deployed CCIPManager.
///         Run it once on the source chain and once on the destination
///         chain with the matching env values.
/// @dev Env (set the ones relevant to the chain you are configuring):
///        MANAGER_ADDRESS            (required)
///        DESTINATION_CHAIN_SELECTOR + RECEIVER_ADDRESS   (source chain)
///        SOURCE_CHAIN_SELECTOR      + SENDER_ADDRESS     (destination chain)
///      Example lane (CCIP Directory):
///        Avalanche Fuji selector   = 14767482510784806043
///        Ethereum Sepolia selector = 16015286601757825753
contract ConfigureCCIP is Script {
    function run() external {
        CCIPManager manager = CCIPManager(vm.envAddress("MANAGER_ADDRESS"));

        uint64 destinationSelector = uint64(vm.envOr("DESTINATION_CHAIN_SELECTOR", uint256(0)));
        address receiver = vm.envOr("RECEIVER_ADDRESS", address(0));
        uint64 sourceSelector = uint64(vm.envOr("SOURCE_CHAIN_SELECTOR", uint256(0)));
        address sender = vm.envOr("SENDER_ADDRESS", address(0));

        vm.startBroadcast();
        if (destinationSelector != 0) {
            manager.setDestinationChainAllowed(destinationSelector, true);
            console.log("Destination chain allowlisted:", destinationSelector);
            if (receiver != address(0)) {
                manager.setReceiverAllowed(destinationSelector, receiver, true);
                console.log("Receiver allowlisted:", receiver);
            }
        }
        if (sourceSelector != 0) {
            manager.setSourceChainAllowed(sourceSelector, true);
            console.log("Source chain allowlisted:", sourceSelector);
            if (sender != address(0)) {
                manager.setSenderAllowed(sourceSelector, sender, true);
                console.log("Sender allowlisted:", sender);
            }
        }
        vm.stopBroadcast();
    }
}
