// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { CCIPTestBase } from "./helpers/CCIPTestBase.sol";
import { CCIPReceiver } from "../src/CCIPReceiver.sol";
import { CCIPMessageHandler } from "../src/CCIPMessageHandler.sol";
import { Client } from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

contract CCIPReceiverTest is CCIPTestBase {
    function _payload(string memory text) internal view returns (bytes memory) {
        return receiver.encodeMessage(
            CCIPMessageHandler.CrossChainMessage({
                messageType: CCIPMessageHandler.MessageType.Text,
                originalSender: user,
                text: text,
                payload: "",
                sentAt: block.timestamp
            })
        );
    }

    function test_Deployment() public view {
        assertEq(receiver.getRouter(), address(router));
        assertEq(address(receiver.manager()), address(manager));
        assertEq(receiver.receivedMessageCount(), 0);
    }

    function test_ReceiveMessage_Success() public {
        bytes32 messageId = keccak256("msg-1");
        router.deliverMessage(address(receiver), messageId, FUJI_SELECTOR, address(sender), _payload("gm"));

        assertTrue(receiver.isMessageProcessed(messageId));
        assertEq(receiver.receivedMessageCount(), 1);
        assertEq(receiver.lastReceivedMessageId(), messageId);

        CCIPReceiver.ReceivedMessage memory received = receiver.getReceivedMessage(messageId);
        assertTrue(received.processed);
        assertFalse(received.failed);
        assertEq(received.sourceChainSelector, FUJI_SELECTOR);
        assertEq(received.sender, address(sender));
        assertEq(received.originalSender, user);
        assertEq(received.text, "gm");
    }

    function test_RevertWhen_SourceChainNotAllowed() public {
        uint64 unknownSelector = 424242;
        bytes memory payload = _payload("hi");
        vm.expectRevert(abi.encodeWithSelector(CCIPReceiver.SourceChainNotAllowed.selector, unknownSelector));
        router.deliverMessage(address(receiver), keccak256("msg-x"), unknownSelector, address(sender), payload);
    }

    function test_RevertWhen_SenderNotAllowed() public {
        bytes memory payload = _payload("hi");
        vm.expectRevert(abi.encodeWithSelector(CCIPReceiver.SenderNotAllowed.selector, FUJI_SELECTOR, stranger));
        router.deliverMessage(address(receiver), keccak256("msg-y"), FUJI_SELECTOR, stranger, payload);
    }

    function test_RevertWhen_DuplicateMessage() public {
        bytes32 messageId = keccak256("dup");
        router.deliverMessage(address(receiver), messageId, FUJI_SELECTOR, address(sender), _payload("once"));
        bytes memory payload = _payload("twice");
        vm.expectRevert(abi.encodeWithSelector(CCIPMessageHandler.DuplicateMessage.selector, messageId));
        router.deliverMessage(address(receiver), messageId, FUJI_SELECTOR, address(sender), payload);
        assertEq(receiver.receivedMessageCount(), 1);
    }

    function test_InvalidPayload_RecordedAsFailedNotReverted() public {
        bytes32 messageId = keccak256("bad-payload");
        vm.expectEmit(true, true, false, false, address(receiver));
        emit CCIPReceiver.MessageProcessingFailed(messageId, FUJI_SELECTOR, address(sender));
        router.deliverMessage(address(receiver), messageId, FUJI_SELECTOR, address(sender), hex"deadbeef");

        CCIPReceiver.ReceivedMessage memory received = receiver.getReceivedMessage(messageId);
        assertTrue(received.failed);
        assertFalse(received.processed);
        // Consumed: a redelivery is a duplicate, not an infinite retry.
        assertTrue(receiver.isMessageProcessed(messageId));
    }

    function test_RevertWhen_Paused() public {
        bytes memory payload = _payload("hi");
        vm.prank(owner);
        manager.pause();
        vm.expectRevert(CCIPReceiver.ApplicationPaused.selector);
        router.deliverMessage(address(receiver), keccak256("paused"), FUJI_SELECTOR, address(sender), payload);
    }

    function test_RevertWhen_CalledByNonRouter() public {
        // Chainlink's CCIPReceiver base rejects anyone but the router.
        Client.Any2EVMMessage memory message = Client.Any2EVMMessage({
            messageId: keccak256("spoofed"),
            sourceChainSelector: FUJI_SELECTOR,
            sender: abi.encode(address(sender)),
            data: _payload("spoofed"),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });
        vm.prank(stranger);
        vm.expectRevert();
        receiver.ccipReceive(message);
    }
}
