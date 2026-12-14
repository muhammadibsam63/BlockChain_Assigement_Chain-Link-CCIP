// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {IRouterClient} from "@chainlink/contracts-ccip/contracts/interfaces/IRouterClient.sol";
import {IAny2EVMMessageReceiver} from "@chainlink/contracts-ccip/contracts/interfaces/IAny2EVMMessageReceiver.sol";
import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

/// @title MockCCIPRouter
/// @notice Local test double implementing Chainlink's official IRouterClient
///         interface. It models the behaviour the application relies on:
///         chain-support checks, fee quoting, fee collection (native or
///         ERC20), token pulling and — optionally — synchronous delivery to
///         the destination receiver, mimicking CCIP execution on the
///         destination chain (tokens land on the receiver, then
///         `ccipReceive` is called by the router).
/// @dev This is NOT Chainlink infrastructure and must never be deployed to a
///      live network as a substitute for the real CCIP Router. For fork /
///      local simulation against real CCIP contracts, Chainlink's
///      `chainlink-local` CCIPLocalSimulator is the official alternative.
contract MockCCIPRouter is IRouterClient {
    using SafeERC20 for IERC20;

    uint256 public fee = 0.01 ether;
    uint64 public mockSourceChainSelector;
    bool public autoDeliver = true;

    mapping(uint64 chainSelector => bool supported) public supportedChains;

    uint256 public messageCounter;
    bytes32 public lastMessageId;
    uint64 public lastDestinationChainSelector;
    address public lastSender;
    bytes public lastData;

    event MockMessageSent(
        bytes32 indexed messageId, uint64 indexed destinationChainSelector, address indexed sender, bytes data
    );
    event MockMessageDelivered(bytes32 indexed messageId, address indexed receiver);

    error InsufficientNativeFee(uint256 required, uint256 provided);

    constructor(uint64 mockSourceChainSelector_) {
        mockSourceChainSelector = mockSourceChainSelector_;
    }

    function setFee(uint256 newFee) external {
        fee = newFee;
    }

    function setSupportedChain(uint64 chainSelector, bool supported) external {
        supportedChains[chainSelector] = supported;
    }

    function setAutoDeliver(bool enabled) external {
        autoDeliver = enabled;
    }

    function setMockSourceChainSelector(uint64 chainSelector) external {
        mockSourceChainSelector = chainSelector;
    }

    function isChainSupported(uint64 destChainSelector) external view returns (bool supported) {
        return supportedChains[destChainSelector];
    }

    function getFee(uint64 destinationChainSelector, Client.EVM2AnyMessage memory)
        external
        view
        returns (uint256)
    {
        if (!supportedChains[destinationChainSelector]) {
            revert UnsupportedDestinationChain(destinationChainSelector);
        }
        return fee;
    }

    function ccipSend(uint64 destinationChainSelector, Client.EVM2AnyMessage calldata message)
        external
        payable
        returns (bytes32 messageId)
    {
        if (!supportedChains[destinationChainSelector]) {
            revert UnsupportedDestinationChain(destinationChainSelector);
        }

        // Collect the fee the way the real router does.
        if (message.feeToken == address(0)) {
            if (msg.value < fee) revert InsufficientNativeFee(fee, msg.value);
        } else {
            IERC20(message.feeToken).safeTransferFrom(msg.sender, address(this), fee);
        }

        address receiver = abi.decode(message.receiver, (address));

        // Pull transferred tokens and deliver them to the receiver,
        // simulating lock/burn on source + release/mint on destination.
        for (uint256 i = 0; i < message.tokenAmounts.length; i++) {
            IERC20(message.tokenAmounts[i].token).safeTransferFrom(
                msg.sender, receiver, message.tokenAmounts[i].amount
            );
        }

        messageCounter++;
        messageId = keccak256(
            abi.encode(messageCounter, msg.sender, destinationChainSelector, receiver, message.data, block.timestamp)
        );
        lastMessageId = messageId;
        lastDestinationChainSelector = destinationChainSelector;
        lastSender = msg.sender;
        lastData = message.data;

        emit MockMessageSent(messageId, destinationChainSelector, msg.sender, message.data);

        if (autoDeliver && receiver.code.length > 0) {
            Client.Any2EVMMessage memory any2EvmMessage = Client.Any2EVMMessage({
                messageId: messageId,
                sourceChainSelector: mockSourceChainSelector,
                sender: abi.encode(msg.sender),
                data: message.data,
                destTokenAmounts: message.tokenAmounts
            });
            IAny2EVMMessageReceiver(receiver).ccipReceive(any2EvmMessage);
            emit MockMessageDelivered(messageId, receiver);
        }
    }

    /// @notice Test helper: manually deliver a crafted message to a receiver,
    ///         e.g. to simulate an unapproved source chain/sender, a
    ///         duplicate delivery or a malformed payload.
    function deliverMessage(
        address receiver,
        bytes32 messageId,
        uint64 sourceChainSelector,
        address sender,
        bytes calldata data
    ) external {
        Client.Any2EVMMessage memory any2EvmMessage = Client.Any2EVMMessage({
            messageId: messageId,
            sourceChainSelector: sourceChainSelector,
            sender: abi.encode(sender),
            data: data,
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });
        IAny2EVMMessageReceiver(receiver).ccipReceive(any2EvmMessage);
        emit MockMessageDelivered(messageId, receiver);
    }
}
