// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { IRouterClient } from "@chainlink/contracts-ccip/contracts/interfaces/IRouterClient.sol";
import { Client } from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";
import { CCIPManager } from "./CCIPManager.sol";
import { CCIPMessageHandler } from "./CCIPMessageHandler.sol";

/// @title CCIPSender
/// @notice Sends cross-chain messages and CCIP token transfers through the
///         official Chainlink CCIP Router, paying fees in the native token
///         or in LINK.
/// @dev The router address, allowlists and pause state come from CCIPManager.
///      Only allowlisted destination chains and receivers can be targeted.
///      Token transfers use CCIP's tokenAmounts mechanism: the token must be
///      a CCIP-supported token on the lane (registered with a token pool via
///      the TokenAdminRegistry). A plain ERC20 does NOT become cross-chain
///      just by being passed here — see README "How token transfers work".
contract CCIPSender is Ownable, ReentrancyGuard, CCIPMessageHandler {
    using SafeERC20 for IERC20;

    CCIPManager public immutable manager;

    /// @notice Gas limit forwarded for the receiver callback on destination.
    uint256 public receiverGasLimit = 200_000;

    struct SentMessage {
        address sender;
        uint64 destinationChainSelector;
        address receiver;
        address feeToken; // address(0) = native token
        uint256 feePaid;
        address token; // address(0) for message-only sends
        uint256 tokenAmount;
        uint256 sentAt;
        bool exists;
    }

    mapping(bytes32 messageId => SentMessage) public sentMessages;
    bytes32[] public sentMessageIds;

    event MessageSent(
        bytes32 indexed messageId,
        uint64 indexed destinationChainSelector,
        address indexed receiver,
        address sender,
        string text,
        address feeToken,
        uint256 feePaid
    );
    event TokenTransferSent(
        bytes32 indexed messageId,
        uint64 indexed destinationChainSelector,
        address indexed receiver,
        address token,
        uint256 amount,
        address feeToken,
        uint256 feePaid
    );
    event ReceiverGasLimitUpdated(uint256 oldGasLimit, uint256 newGasLimit);
    event NativeWithdrawn(address indexed to, uint256 amount);
    event TokenWithdrawn(address indexed token, address indexed to, uint256 amount);

    error ZeroAddress();
    error ZeroAmount();
    error ApplicationPaused();
    error DestinationChainNotAllowed(uint64 destinationChainSelector);
    error ReceiverNotAllowed(uint64 destinationChainSelector, address receiver);
    error FeeTokenNotAllowed(address feeToken);
    error InsufficientNativeFee(uint256 required, uint256 provided);
    error UnexpectedNativeValue();
    error RefundFailed();
    error WithdrawFailed();
    error InvalidGasLimit();

    constructor(address manager_) Ownable(msg.sender) {
        if (manager_ == address(0)) revert ZeroAddress();
        manager = CCIPManager(manager_);
    }

    receive() external payable { }

    // ------------------------------------------------------------------
    // Sending
    // ------------------------------------------------------------------

    /// @notice Sends a text message to an allowlisted receiver on an
    ///         allowlisted destination chain.
    /// @param destinationChainSelector CCIP chain selector of destination.
    /// @param receiver Receiver contract/account on the destination chain.
    /// @param text Message text (1..1024 bytes).
    /// @param payFeesInLink True to pay the CCIP fee in LINK (caller must
    ///        approve this contract for the fee), false to pay in native
    ///        token via msg.value (excess is refunded).
    /// @return messageId CCIP message ID for tracking on the CCIP Explorer.
    function sendMessage(uint64 destinationChainSelector, address receiver, string calldata text, bool payFeesInLink)
        external
        payable
        nonReentrant
        returns (bytes32 messageId)
    {
        CrossChainMessage memory message = CrossChainMessage({
            messageType: MessageType.Text, originalSender: msg.sender, text: text, payload: "", sentAt: block.timestamp
        });
        return _send(destinationChainSelector, receiver, message, address(0), 0, payFeesInLink);
    }

    /// @notice Sends a message together with a CCIP token transfer.
    /// @dev Caller must approve this contract for `amount` of `token` (and
    ///      for the LINK fee when `payFeesInLink` is true). The token must
    ///      be CCIP-enabled on this lane (token pool registered), otherwise
    ///      the router reverts.
    function sendMessageWithToken(
        uint64 destinationChainSelector,
        address receiver,
        string calldata text,
        address token,
        uint256 amount,
        bool payFeesInLink
    ) external payable nonReentrant returns (bytes32 messageId) {
        if (token == address(0)) revert ZeroAddress();
        if (amount == 0) revert ZeroAmount();
        CrossChainMessage memory message = CrossChainMessage({
            messageType: MessageType.TokenTransfer,
            originalSender: msg.sender,
            text: text,
            payload: "",
            sentAt: block.timestamp
        });
        return _send(destinationChainSelector, receiver, message, token, amount, payFeesInLink);
    }

    /// @notice Quotes the CCIP fee for a text message without sending it.
    function quoteFee(uint64 destinationChainSelector, address receiver, string calldata text, bool payFeesInLink)
        external
        view
        returns (uint256 fee)
    {
        CrossChainMessage memory message = CrossChainMessage({
            messageType: MessageType.Text, originalSender: msg.sender, text: text, payload: "", sentAt: block.timestamp
        });
        Client.EVM2AnyMessage memory evm2AnyMessage = _buildMessage(receiver, message, address(0), 0, payFeesInLink);
        return IRouterClient(manager.router()).getFee(destinationChainSelector, evm2AnyMessage);
    }

    function sentMessageCount() external view returns (uint256) {
        return sentMessageIds.length;
    }

    function getSentMessage(bytes32 messageId) external view returns (SentMessage memory) {
        return sentMessages[messageId];
    }

    // ------------------------------------------------------------------
    // Admin
    // ------------------------------------------------------------------

    function setReceiverGasLimit(uint256 newGasLimit) external onlyOwner {
        if (newGasLimit == 0) revert InvalidGasLimit();
        emit ReceiverGasLimitUpdated(receiverGasLimit, newGasLimit);
        receiverGasLimit = newGasLimit;
    }

    /// @notice Rescues native tokens accidentally sent to this contract.
    function withdrawNative(address to, uint256 amount) external onlyOwner nonReentrant {
        if (to == address(0)) revert ZeroAddress();
        emit NativeWithdrawn(to, amount);
        (bool success,) = payable(to).call{ value: amount }("");
        if (!success) revert WithdrawFailed();
    }

    /// @notice Rescues ERC20 tokens accidentally sent to this contract.
    function withdrawToken(address token, address to, uint256 amount) external onlyOwner {
        if (token == address(0) || to == address(0)) revert ZeroAddress();
        emit TokenWithdrawn(token, to, amount);
        IERC20(token).safeTransfer(to, amount);
    }

    // ------------------------------------------------------------------
    // Internal
    // ------------------------------------------------------------------

    function _send(
        uint64 destinationChainSelector,
        address receiver,
        CrossChainMessage memory message,
        address token,
        uint256 amount,
        bool payFeesInLink
    ) internal returns (bytes32 messageId) {
        // ---- Checks ----
        if (manager.paused()) revert ApplicationPaused();
        if (receiver == address(0)) revert ZeroAddress();
        if (!manager.isDestinationChainAllowed(destinationChainSelector)) {
            revert DestinationChainNotAllowed(destinationChainSelector);
        }
        if (!manager.isReceiverAllowed(destinationChainSelector, receiver)) {
            revert ReceiverNotAllowed(destinationChainSelector, receiver);
        }
        address feeToken = payFeesInLink ? manager.linkToken() : address(0);
        if (!manager.isFeeTokenAllowed(feeToken)) revert FeeTokenNotAllowed(feeToken);

        IRouterClient router = IRouterClient(manager.router());
        Client.EVM2AnyMessage memory evm2AnyMessage = _buildMessage(receiver, message, token, amount, payFeesInLink);
        uint256 fee = router.getFee(destinationChainSelector, evm2AnyMessage);

        if (payFeesInLink) {
            if (msg.value != 0) revert UnexpectedNativeValue();
        } else if (msg.value < fee) {
            revert InsufficientNativeFee(fee, msg.value);
        }

        // ---- Effects / Interactions (pull funds, approve router, send) ----
        if (token != address(0)) {
            IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
            IERC20(token).forceApprove(address(router), amount);
        }
        if (payFeesInLink) {
            IERC20(feeToken).safeTransferFrom(msg.sender, address(this), fee);
            IERC20(feeToken).forceApprove(address(router), fee);
            messageId = router.ccipSend(destinationChainSelector, evm2AnyMessage);
        } else {
            messageId = router.ccipSend{ value: fee }(destinationChainSelector, evm2AnyMessage);
        }

        sentMessages[messageId] = SentMessage({
            sender: msg.sender,
            destinationChainSelector: destinationChainSelector,
            receiver: receiver,
            feeToken: feeToken,
            feePaid: fee,
            token: token,
            tokenAmount: amount,
            sentAt: block.timestamp,
            exists: true
        });
        sentMessageIds.push(messageId);

        emit MessageSent(messageId, destinationChainSelector, receiver, msg.sender, message.text, feeToken, fee);
        if (token != address(0)) {
            emit TokenTransferSent(messageId, destinationChainSelector, receiver, token, amount, feeToken, fee);
        }

        // Refund excess native fee (router keeps overpayments, so we only
        // forward the exact quoted fee and return the rest).
        if (!payFeesInLink && msg.value > fee) {
            (bool success,) = payable(msg.sender).call{ value: msg.value - fee }("");
            if (!success) revert RefundFailed();
        }
    }

    function _buildMessage(
        address receiver,
        CrossChainMessage memory message,
        address token,
        uint256 amount,
        bool payFeesInLink
    ) internal view returns (Client.EVM2AnyMessage memory) {
        Client.EVMTokenAmount[] memory tokenAmounts;
        if (token != address(0)) {
            tokenAmounts = new Client.EVMTokenAmount[](1);
            tokenAmounts[0] = Client.EVMTokenAmount({ token: token, amount: amount });
        } else {
            tokenAmounts = new Client.EVMTokenAmount[](0);
        }
        return Client.EVM2AnyMessage({
            receiver: abi.encode(receiver),
            data: encodeMessage(message),
            tokenAmounts: tokenAmounts,
            feeToken: payFeesInLink ? manager.linkToken() : address(0),
            extraArgs: Client._argsToBytes(
                Client.GenericExtraArgsV2({ gasLimit: receiverGasLimit, allowOutOfOrderExecution: false })
            )
        });
    }
}
