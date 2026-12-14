// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {
    CCIPReceiver as ChainlinkCCIPReceiver
} from "@chainlink/contracts-ccip/contracts/applications/CCIPReceiver.sol";
import { Client } from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";
import { CCIPManager } from "./CCIPManager.sol";
import { CCIPMessageHandler } from "./CCIPMessageHandler.sol";

/// @title CCIPReceiver
/// @notice Receives and processes Chainlink CCIP messages securely.
/// @dev Inherits Chainlink's official CCIPReceiver base contract, which
///      guarantees `ccipReceive` can only be called by the CCIP Router.
///      On top of that this contract adds application-layer checks:
///      source-chain allowlist, sender-contract allowlist, duplicate
///      (replay) protection and structured payload validation.
///      Tokens delivered by CCIP are transferred to this contract by the
///      token pools before the callback; the owner can forward them with
///      `withdrawToken`.
contract CCIPReceiver is ChainlinkCCIPReceiver, Ownable, ReentrancyGuard, CCIPMessageHandler {
    using SafeERC20 for IERC20;

    CCIPManager public immutable manager;

    struct ReceivedMessage {
        uint64 sourceChainSelector;
        address sender; // sending contract on the source chain
        address originalSender; // initiator recorded inside the payload
        MessageType messageType;
        string text;
        uint256 tokenAmountCount;
        uint256 receivedAt;
        bool processed;
        bool failed;
    }

    mapping(bytes32 messageId => ReceivedMessage) public receivedMessages;
    bytes32[] public receivedMessageIds;
    bytes32 public lastReceivedMessageId;

    event MessageReceived(
        bytes32 indexed messageId,
        uint64 indexed sourceChainSelector,
        address indexed sender,
        address originalSender,
        string text
    );
    event MessageProcessingFailed(bytes32 indexed messageId, uint64 indexed sourceChainSelector, address sender);
    event TokenReceived(bytes32 indexed messageId, address indexed token, uint256 amount);
    event TokenWithdrawn(address indexed token, address indexed to, uint256 amount);

    error ZeroAddress();
    error ApplicationPaused();
    error SourceChainNotAllowed(uint64 sourceChainSelector);
    error SenderNotAllowed(uint64 sourceChainSelector, address sender);
    error InvalidSenderEncoding();
    error RouterManagerMismatch(address managerRouter, address receiverRouter);

    /// @param router_ CCIP Router on this (destination) chain.
    /// @param manager_ CCIPManager deployed on this chain; its router must
    ///        match `router_` so configuration cannot drift from the
    ///        immutable router bound by Chainlink's base contract.
    constructor(address router_, address manager_) ChainlinkCCIPReceiver(router_) Ownable(msg.sender) {
        if (manager_ == address(0)) revert ZeroAddress();
        manager = CCIPManager(manager_);
        if (manager.router() != router_) revert RouterManagerMismatch(manager.router(), router_);
    }

    function receivedMessageCount() external view returns (uint256) {
        return receivedMessageIds.length;
    }

    function getReceivedMessage(bytes32 messageId) external view returns (ReceivedMessage memory) {
        return receivedMessages[messageId];
    }

    /// @notice Forwards tokens delivered via CCIP (or sent by mistake).
    function withdrawToken(address token, address to, uint256 amount) external onlyOwner {
        if (token == address(0) || to == address(0)) revert ZeroAddress();
        emit TokenWithdrawn(token, to, amount);
        IERC20(token).safeTransfer(to, amount);
    }

    /// @dev Called only by the CCIP Router (enforced by Chainlink's base
    ///      contract). Reverting here makes CCIP mark execution as failed
    ///      and eligible for manual re-execution, so hard rejections
    ///      (unapproved chain/sender, paused, duplicate) revert, while a
    ///      malformed payload is recorded as failed and consumed so it is
    ///      not retried forever.
    function _ccipReceive(Client.Any2EVMMessage memory message) internal override nonReentrant {
        // ---- Checks ----
        if (manager.paused()) revert ApplicationPaused();
        if (!manager.isSourceChainAllowed(message.sourceChainSelector)) {
            revert SourceChainNotAllowed(message.sourceChainSelector);
        }
        if (message.sender.length != 32) revert InvalidSenderEncoding();
        address sender = abi.decode(message.sender, (address));
        if (!manager.isSenderAllowed(message.sourceChainSelector, sender)) {
            revert SenderNotAllowed(message.sourceChainSelector, sender);
        }

        // ---- Effects: duplicate protection before processing ----
        _markMessageProcessed(message.messageId);
        receivedMessageIds.push(message.messageId);
        lastReceivedMessageId = message.messageId;

        // ---- Decode payload (soft-fail on malformed data) ----
        try this.decodeMessage(message.data) returns (CrossChainMessage memory decoded) {
            receivedMessages[message.messageId] = ReceivedMessage({
                sourceChainSelector: message.sourceChainSelector,
                sender: sender,
                originalSender: decoded.originalSender,
                messageType: decoded.messageType,
                text: decoded.text,
                tokenAmountCount: message.destTokenAmounts.length,
                receivedAt: block.timestamp,
                processed: true,
                failed: false
            });
            emit MessageReceived(
                message.messageId, message.sourceChainSelector, sender, decoded.originalSender, decoded.text
            );
        } catch {
            receivedMessages[message.messageId] = ReceivedMessage({
                sourceChainSelector: message.sourceChainSelector,
                sender: sender,
                originalSender: address(0),
                messageType: MessageType.Text,
                text: "",
                tokenAmountCount: message.destTokenAmounts.length,
                receivedAt: block.timestamp,
                processed: false,
                failed: true
            });
            emit MessageProcessingFailed(message.messageId, message.sourceChainSelector, sender);
        }

        for (uint256 i = 0; i < message.destTokenAmounts.length; i++) {
            emit TokenReceived(message.messageId, message.destTokenAmounts[i].token, message.destTokenAmounts[i].amount);
        }
    }
}
