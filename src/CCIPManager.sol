// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";

/// @title CCIPManager
/// @notice Central configuration and access-control registry for the CCIP
///         application: router, LINK fee token, approved destination/source
///         chains, approved sender/receiver contracts, approved fee tokens
///         and an emergency pause switch shared by sender and receiver.
/// @dev CCIP itself will deliver messages from any source chain/sender that
///      pays the fee. Restricting *which* chains and contracts this
///      application talks to is an application-layer responsibility and is
///      enforced here (allowlist pattern recommended by Chainlink docs).
contract CCIPManager is Ownable, Pausable {
    /// @notice CCIP Router address on this chain.
    address public router;
    /// @notice LINK token address on this chain (used for fee payment).
    address public linkToken;

    mapping(uint64 chainSelector => bool allowed) public allowedDestinationChains;
    mapping(uint64 chainSelector => bool allowed) public allowedSourceChains;
    /// @dev Approved sending contracts per source chain selector.
    mapping(uint64 chainSelector => mapping(address sender => bool allowed)) public allowedSenders;
    /// @dev Approved receiving contracts/accounts per destination chain selector.
    mapping(uint64 chainSelector => mapping(address receiver => bool allowed)) public allowedReceivers;
    /// @dev Approved ERC20 fee tokens (address(0) = native token, always allowed).
    mapping(address feeToken => bool allowed) public allowedFeeTokens;

    event RouterUpdated(address indexed oldRouter, address indexed newRouter);
    event LinkTokenUpdated(address indexed oldLinkToken, address indexed newLinkToken);
    event DestinationChainAllowlistUpdated(uint64 indexed chainSelector, bool allowed);
    event SourceChainAllowlistUpdated(uint64 indexed chainSelector, bool allowed);
    event SenderAllowlistUpdated(uint64 indexed chainSelector, address indexed sender, bool allowed);
    event ReceiverAllowlistUpdated(uint64 indexed chainSelector, address indexed receiver, bool allowed);
    event FeeTokenAllowlistUpdated(address indexed feeToken, bool allowed);

    error ZeroAddress();
    error ZeroChainSelector();

    /// @param router_ CCIP Router on this chain (see CCIP Directory).
    /// @param linkToken_ LINK token on this chain.
    constructor(address router_, address linkToken_) Ownable(msg.sender) {
        if (router_ == address(0) || linkToken_ == address(0)) revert ZeroAddress();
        router = router_;
        linkToken = linkToken_;
        allowedFeeTokens[linkToken_] = true;
        emit RouterUpdated(address(0), router_);
        emit LinkTokenUpdated(address(0), linkToken_);
        emit FeeTokenAllowlistUpdated(linkToken_, true);
    }

    // ------------------------------------------------------------------
    // Admin configuration (onlyOwner)
    // ------------------------------------------------------------------

    /// @notice Updates the CCIP Router. Note: an already-deployed
    ///         CCIPReceiver binds its router immutably (Chainlink base
    ///         contract), so changing the router requires redeploying the
    ///         receiver. The sender reads the router from here dynamically.
    function setRouter(address newRouter) external onlyOwner {
        if (newRouter == address(0)) revert ZeroAddress();
        emit RouterUpdated(router, newRouter);
        router = newRouter;
    }

    function setLinkToken(address newLinkToken) external onlyOwner {
        if (newLinkToken == address(0)) revert ZeroAddress();
        emit LinkTokenUpdated(linkToken, newLinkToken);
        linkToken = newLinkToken;
        allowedFeeTokens[newLinkToken] = true;
        emit FeeTokenAllowlistUpdated(newLinkToken, true);
    }

    function setDestinationChainAllowed(uint64 chainSelector, bool allowed) external onlyOwner {
        if (chainSelector == 0) revert ZeroChainSelector();
        allowedDestinationChains[chainSelector] = allowed;
        emit DestinationChainAllowlistUpdated(chainSelector, allowed);
    }

    function setSourceChainAllowed(uint64 chainSelector, bool allowed) external onlyOwner {
        if (chainSelector == 0) revert ZeroChainSelector();
        allowedSourceChains[chainSelector] = allowed;
        emit SourceChainAllowlistUpdated(chainSelector, allowed);
    }

    function setSenderAllowed(uint64 chainSelector, address sender, bool allowed) external onlyOwner {
        if (chainSelector == 0) revert ZeroChainSelector();
        if (sender == address(0)) revert ZeroAddress();
        allowedSenders[chainSelector][sender] = allowed;
        emit SenderAllowlistUpdated(chainSelector, sender, allowed);
    }

    function setReceiverAllowed(uint64 chainSelector, address receiver, bool allowed) external onlyOwner {
        if (chainSelector == 0) revert ZeroChainSelector();
        if (receiver == address(0)) revert ZeroAddress();
        allowedReceivers[chainSelector][receiver] = allowed;
        emit ReceiverAllowlistUpdated(chainSelector, receiver, allowed);
    }

    function setFeeTokenAllowed(address feeToken, bool allowed) external onlyOwner {
        if (feeToken == address(0)) revert ZeroAddress();
        allowedFeeTokens[feeToken] = allowed;
        emit FeeTokenAllowlistUpdated(feeToken, allowed);
    }

    /// @notice Emergency pause: blocks sending and receiving application-wide.
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    // ------------------------------------------------------------------
    // Views used by sender / receiver
    // ------------------------------------------------------------------

    function isDestinationChainAllowed(uint64 chainSelector) external view returns (bool) {
        return allowedDestinationChains[chainSelector];
    }

    function isSourceChainAllowed(uint64 chainSelector) external view returns (bool) {
        return allowedSourceChains[chainSelector];
    }

    function isSenderAllowed(uint64 chainSelector, address sender) external view returns (bool) {
        return allowedSenders[chainSelector][sender];
    }

    function isReceiverAllowed(uint64 chainSelector, address receiver) external view returns (bool) {
        return allowedReceivers[chainSelector][receiver];
    }

    /// @notice Native-token fees (address(0)) are always permitted; ERC20 fee
    ///         tokens must be allowlisted (LINK is allowlisted by default).
    function isFeeTokenAllowed(address feeToken) external view returns (bool) {
        return feeToken == address(0) || allowedFeeTokens[feeToken];
    }
}
