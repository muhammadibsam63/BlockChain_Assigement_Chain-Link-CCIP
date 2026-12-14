// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title CCIPMessageHandler
/// @notice Structured application-level message encoding, decoding, validation
///         and duplicate-processing protection for Chainlink CCIP messages.
/// @dev Chainlink CCIP transports opaque `bytes` payloads and guarantees
///      delivery of the message that was sent on the source chain. The
///      *application* is responsible for defining and validating the payload
///      format, which is what this contract does. It is inherited by both the
///      sender (encoding) and the receiver (decoding + replay protection).
abstract contract CCIPMessageHandler {
    /// @notice Application-level message categories.
    enum MessageType {
        Text,
        TokenTransfer,
        ArbitraryData
    }

    /// @notice The structured payload carried inside a CCIP message.
    /// @param messageType Category of the message.
    /// @param originalSender The EOA/contract that initiated the send on the
    ///        source chain (the CCIP `sender` is the sending contract).
    /// @param text Human-readable text payload (may be empty for token-only
    ///        messages of type `TokenTransfer`).
    /// @param payload Optional additional application data.
    /// @param sentAt Source-chain timestamp when the message was created.
    struct CrossChainMessage {
        MessageType messageType;
        address originalSender;
        string text;
        bytes payload;
        uint256 sentAt;
    }

    uint256 public constant MAX_TEXT_LENGTH = 1024;
    uint256 public constant MAX_PAYLOAD_LENGTH = 4096;

    /// @notice Application-layer duplicate protection: message IDs that have
    ///         already been processed (successfully or as failed).
    mapping(bytes32 messageId => bool processed) internal s_processedMessages;

    error InvalidMessageType(uint8 messageType);
    error InvalidOriginalSender();
    error EmptyTextMessage();
    error TextTooLong(uint256 length, uint256 maxLength);
    error PayloadTooLong(uint256 length, uint256 maxLength);
    error DuplicateMessage(bytes32 messageId);
    error EmptyPayload();

    /// @notice Returns true if a message ID was already processed.
    function isMessageProcessed(bytes32 messageId) public view returns (bool) {
        return s_processedMessages[messageId];
    }

    /// @notice Encodes a structured message into CCIP payload bytes.
    /// @dev Validates the message before encoding so invalid payloads are
    ///      rejected on the source chain instead of failing on destination.
    function encodeMessage(CrossChainMessage memory message) public pure returns (bytes memory) {
        _validateMessage(message);
        return abi.encode(message);
    }

    /// @notice Decodes CCIP payload bytes into a structured message.
    /// @dev External + pure so the receiver can wrap it in try/catch and
    ///      record malformed payloads as failed instead of reverting the
    ///      whole CCIP execution (which would otherwise be retried forever).
    function decodeMessage(bytes calldata data) external pure returns (CrossChainMessage memory message) {
        if (data.length == 0) revert EmptyPayload();
        message = abi.decode(data, (CrossChainMessage));
        _validateMessage(message);
    }

    /// @dev Validates message type, sender and payload sizes.
    function _validateMessage(CrossChainMessage memory message) internal pure {
        if (uint8(message.messageType) > uint8(MessageType.ArbitraryData)) {
            revert InvalidMessageType(uint8(message.messageType));
        }
        if (message.originalSender == address(0)) revert InvalidOriginalSender();
        if (message.messageType == MessageType.Text && bytes(message.text).length == 0) {
            revert EmptyTextMessage();
        }
        if (bytes(message.text).length > MAX_TEXT_LENGTH) {
            revert TextTooLong(bytes(message.text).length, MAX_TEXT_LENGTH);
        }
        if (message.payload.length > MAX_PAYLOAD_LENGTH) {
            revert PayloadTooLong(message.payload.length, MAX_PAYLOAD_LENGTH);
        }
    }

    /// @dev Marks a message as processed, reverting on duplicates.
    ///      Checks-effects-interactions: state is updated before any
    ///      external interaction in the receiver.
    function _markMessageProcessed(bytes32 messageId) internal {
        if (s_processedMessages[messageId]) revert DuplicateMessage(messageId);
        s_processedMessages[messageId] = true;
    }
}
