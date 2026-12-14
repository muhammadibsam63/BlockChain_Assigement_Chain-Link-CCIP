// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { CCIPTestBase } from "./helpers/CCIPTestBase.sol";
import { CCIPReceiver } from "../src/CCIPReceiver.sol";
import { MockCCIPRouter } from "../mocks/MockCCIPRouter.sol";
import { IRouterClient } from "@chainlink/contracts-ccip/contracts/interfaces/IRouterClient.sol";
import { Client } from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

/// @notice End-to-end local simulation: user -> CCIPSender -> MockCCIPRouter
///         -> CCIPReceiver, including fee payment, message tracking and
///         token accounting. No live CCIP network is used.
contract CCIPIntegrationTest is CCIPTestBase {
    function test_EndToEnd_MessageNativeFee() public {
        vm.prank(user);
        bytes32 messageId =
            sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, address(receiver), "Hello from Fuji", false);

        // Sender-side tracking
        assertTrue(sender.getSentMessage(messageId).exists);
        // Receiver-side processing (mock delivered synchronously)
        CCIPReceiver.ReceivedMessage memory received = receiver.getReceivedMessage(messageId);
        assertTrue(received.processed);
        assertEq(received.text, "Hello from Fuji");
        assertEq(received.originalSender, user);
        assertEq(received.sender, address(sender));
        assertEq(receiver.lastReceivedMessageId(), messageId);
    }

    function test_EndToEnd_MessageLinkFee() public {
        _approveLinkFee();
        vm.prank(user);
        bytes32 messageId = sender.sendMessage(SEPOLIA_SELECTOR, address(receiver), "LINK paid", true);
        assertEq(receiver.getReceivedMessage(messageId).text, "LINK paid");
        assertEq(link.balanceOf(address(router)), FEE);
    }

    function test_EndToEnd_TokenTransferWithMessage() public {
        uint256 amount = 7 ether;
        vm.startPrank(user);
        token.approve(address(sender), amount);
        bytes32 messageId = sender.sendMessageWithToken{ value: FEE }(
            SEPOLIA_SELECTOR, address(receiver), "7 CCT for you", address(token), amount, false
        );
        vm.stopPrank();

        CCIPReceiver.ReceivedMessage memory received = receiver.getReceivedMessage(messageId);
        assertTrue(received.processed);
        assertEq(received.tokenAmountCount, 1);
        assertEq(token.balanceOf(address(receiver)), amount);

        // Owner forwards delivered tokens to the final recipient.
        vm.prank(owner);
        receiver.withdrawToken(address(token), stranger, amount);
        assertEq(token.balanceOf(stranger), amount);
        assertEq(token.balanceOf(address(receiver)), 0);
    }

    function test_MockRouter_UnsupportedChainReverts() public {
        assertFalse(router.isChainSupported(12345));
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(IRouterClient.UnsupportedDestinationChain.selector, uint64(12345)));
        router.getFee(12345, _emptyMessage());
    }

    function test_MockRouter_NoAutoDeliver() public {
        router.setAutoDeliver(false);
        vm.prank(user);
        bytes32 messageId = sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, address(receiver), "in flight", false);
        assertTrue(sender.getSentMessage(messageId).exists);
        assertEq(receiver.receivedMessageCount(), 0);
        assertEq(router.lastMessageId(), messageId);
    }

    function test_PauseBlocksWholeFlow_ThenUnpauseRestores() public {
        vm.prank(owner);
        manager.pause();
        vm.prank(user);
        vm.expectRevert();
        sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, address(receiver), "blocked", false);

        vm.prank(owner);
        manager.unpause();
        vm.prank(user);
        bytes32 messageId = sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, address(receiver), "flowing", false);
        assertTrue(receiver.getReceivedMessage(messageId).processed);
    }

    function _emptyMessage() internal view returns (Client.EVM2AnyMessage memory) {
        return Client.EVM2AnyMessage({
            receiver: abi.encode(address(receiver)),
            data: "",
            tokenAmounts: new Client.EVMTokenAmount[](0),
            feeToken: address(0),
            extraArgs: ""
        });
    }
}
