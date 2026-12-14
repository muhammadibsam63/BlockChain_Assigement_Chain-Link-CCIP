// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Script, console } from "forge-std/Script.sol";
import { CrossChainToken } from "../src/CrossChainToken.sol";

/// @notice Deploys CrossChainToken on one chain. Deploy on BOTH chains, then
///         register a BurnMintTokenPool for it in the TokenAdminRegistry on
///         each chain before it can move via CCIP (see README).
/// @dev Optional env: TOKEN_NAME, TOKEN_SYMBOL, TOKEN_MAX_SUPPLY,
///      TOKEN_INITIAL_SUPPLY (whole tokens, 18 decimals applied).
contract DeployToken is Script {
    function run() external returns (CrossChainToken token) {
        string memory name_ = vm.envOr("TOKEN_NAME", string("Cross Chain Token"));
        string memory symbol_ = vm.envOr("TOKEN_SYMBOL", string("CCT"));
        uint256 maxSupply = vm.envOr("TOKEN_MAX_SUPPLY", uint256(1_000_000)) * 1 ether;
        uint256 initialSupply = vm.envOr("TOKEN_INITIAL_SUPPLY", uint256(10_000)) * 1 ether;

        vm.startBroadcast();
        token = new CrossChainToken(name_, symbol_, maxSupply, initialSupply, msg.sender);
        vm.stopBroadcast();

        console.log("CrossChainToken:", address(token));
    }
}
