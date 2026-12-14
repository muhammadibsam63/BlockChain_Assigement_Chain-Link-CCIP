// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { CCIPTestBase } from "./helpers/CCIPTestBase.sol";
import { CCIPSender } from "../src/CCIPSender.sol";

contract CCIPSenderTest is CCIPTestBase {
    function test_Deployment() public view {
        assertEq(address(sender.manager()), address(manager));
        assertEq(sender.owner(), owner);
        assertEq(sender.receiverGasLimit(), 200_000);
        assertEq(sender.sentMessageCount(), 0);
    }

    function test_SendMessage_NativeFee() public {
        uint256 userBalanceBefore = user.balance;
        vm.prank(user);
        bytes32 messageId = sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, address(receiver), "Hello CCIP", false);

        assertTrue(messageId != bytes32(0));
        assertEq(user.balance, userBalanceBefore - FEE);
        assertEq(address(router).balance, FEE);
        assertEq(sender.sentMessageCount(), 1);

        CCIPSender.SentMessage memory sent = sender.getSentMessage(messageId);
        assertTrue(sent.exists);
        assertEq(sent.sender, user);
        assertEq(sent.destinationChainSelector, SEPOLIA_SELECTOR);
        assertEq(sent.receiver, address(receiver));
        assertEq(sent.feeToken, address(0));
        assertEq(sent.feePaid, FEE);
    }

    function test_SendMessage_NativeFee_ExcessRefunded() public {
        uint256 userBalanceBefore = user.balance;
        vm.prank(user);
        sender.sendMessage{ value: 1 ether }(SEPOLIA_SELECTOR, address(receiver), "refund me", false);
        assertEq(user.balance, userBalanceBefore - FEE);
    }

    function test_SendMessage_LinkFee() public {
        uint256 linkBefore = link.balanceOf(user);
        _approveLinkFee();
        vm.prank(user);
        bytes32 messageId = sender.sendMessage(SEPOLIA_SELECTOR, address(receiver), "Paid in LINK", true);

        assertEq(link.balanceOf(user), linkBefore - FEE);
        assertEq(link.balanceOf(address(router)), FEE);
        CCIPSender.SentMessage memory sent = sender.getSentMessage(messageId);
        assertEq(sent.feeToken, address(link));
        assertEq(sent.feePaid, FEE);
    }

    function test_QuoteFee() public {
        vm.prank(user);
        uint256 fee = sender.quoteFee(SEPOLIA_SELECTOR, address(receiver), "quote", false);
        assertEq(fee, FEE);
    }

    function test_RevertWhen_InsufficientNativeFee() public {
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(CCIPSender.InsufficientNativeFee.selector, FEE, FEE - 1));
        sender.sendMessage{ value: FEE - 1 }(SEPOLIA_SELECTOR, address(receiver), "too cheap", false);
    }

    function test_RevertWhen_LinkFeeWithNativeValue() public {
        _approveLinkFee();
        vm.prank(user);
        vm.expectRevert(CCIPSender.UnexpectedNativeValue.selector);
        sender.sendMessage{ value: 1 }(SEPOLIA_SELECTOR, address(receiver), "mixed fees", true);
    }

    function test_RevertWhen_DestinationChainNotAllowed() public {
        uint64 unknownSelector = 999;
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(CCIPSender.DestinationChainNotAllowed.selector, unknownSelector));
        sender.sendMessage{ value: FEE }(unknownSelector, address(receiver), "nowhere", false);
    }

    function test_RevertWhen_ReceiverNotAllowed() public {
        vm.prank(user);
        vm.expectRevert(abi.encodeWithSelector(CCIPSender.ReceiverNotAllowed.selector, SEPOLIA_SELECTOR, stranger));
        sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, stranger, "unapproved receiver", false);
    }

    function test_RevertWhen_ZeroReceiver() public {
        vm.prank(user);
        vm.expectRevert(CCIPSender.ZeroAddress.selector);
        sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, address(0), "zero", false);
    }

    function test_RevertWhen_EmptyText() public {
        vm.prank(user);
        vm.expectRevert(); // CCIPMessageHandler.EmptyTextMessage
        sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, address(receiver), "", false);
    }

    function test_RevertWhen_Paused() public {
        vm.prank(owner);
        manager.pause();
        vm.prank(user);
        vm.expectRevert(CCIPSender.ApplicationPaused.selector);
        sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, address(receiver), "paused", false);
    }

    function test_SendMessageWithToken_Accounting() public {
        uint256 amount = 5 ether;
        vm.startPrank(user);
        token.approve(address(sender), amount);
        bytes32 messageId = sender.sendMessageWithToken{ value: FEE }(
            SEPOLIA_SELECTOR, address(receiver), "tokens!", address(token), amount, false
        );
        vm.stopPrank();

        assertEq(token.balanceOf(user), 100 ether - amount);
        // Mock delivery simulates destination mint/release to the receiver.
        assertEq(token.balanceOf(address(receiver)), amount);
        assertEq(token.balanceOf(address(sender)), 0);

        CCIPSender.SentMessage memory sent = sender.getSentMessage(messageId);
        assertEq(sent.token, address(token));
        assertEq(sent.tokenAmount, amount);
    }

    function test_RevertWhen_TokenAmountZero() public {
        vm.prank(user);
        vm.expectRevert(CCIPSender.ZeroAmount.selector);
        sender.sendMessageWithToken{ value: FEE }(SEPOLIA_SELECTOR, address(receiver), "zero", address(token), 0, false);
    }

    function test_OnlyOwnerCanSetGasLimit() public {
        vm.prank(stranger);
        vm.expectRevert();
        sender.setReceiverGasLimit(300_000);

        vm.prank(owner);
        sender.setReceiverGasLimit(300_000);
        assertEq(sender.receiverGasLimit(), 300_000);
    }

    function test_WithdrawNative_OnlyOwner() public {
        vm.prank(user);
        sender.sendMessage{ value: FEE }(SEPOLIA_SELECTOR, address(receiver), "fund router", false);
        vm.deal(address(sender), 1 ether);

        vm.prank(stranger);
        vm.expectRevert();
        sender.withdrawNative(stranger, 1 ether);

        uint256 ownerBefore = owner.balance;
        vm.prank(owner);
        sender.withdrawNative(owner, 1 ether);
        assertEq(owner.balance, ownerBefore + 1 ether);
    }
}
