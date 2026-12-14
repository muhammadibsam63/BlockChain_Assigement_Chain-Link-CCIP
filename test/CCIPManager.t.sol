// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { CCIPTestBase } from "./helpers/CCIPTestBase.sol";
import { CCIPManager } from "../src/CCIPManager.sol";

contract CCIPManagerTest is CCIPTestBase {
    function test_Deployment() public view {
        assertEq(manager.router(), address(router));
        assertEq(manager.linkToken(), address(link));
        assertEq(manager.owner(), owner);
        assertFalse(manager.paused());
        assertTrue(manager.isFeeTokenAllowed(address(0))); // native
        assertTrue(manager.isFeeTokenAllowed(address(link))); // LINK default
        assertFalse(manager.isFeeTokenAllowed(address(token)));
    }

    function test_AllowlistsConfigured() public view {
        assertTrue(manager.isDestinationChainAllowed(SEPOLIA_SELECTOR));
        assertTrue(manager.isSourceChainAllowed(FUJI_SELECTOR));
        assertTrue(manager.isReceiverAllowed(SEPOLIA_SELECTOR, address(receiver)));
        assertTrue(manager.isSenderAllowed(FUJI_SELECTOR, address(sender)));
        assertFalse(manager.isDestinationChainAllowed(FUJI_SELECTOR));
        assertFalse(manager.isSenderAllowed(FUJI_SELECTOR, stranger));
    }

    function test_OwnerCanUpdateConfiguration() public {
        address newRouter = makeAddr("newRouter");
        vm.startPrank(owner);
        manager.setDestinationChainAllowed(SEPOLIA_SELECTOR, false);
        assertFalse(manager.isDestinationChainAllowed(SEPOLIA_SELECTOR));
        manager.setFeeTokenAllowed(address(token), true);
        assertTrue(manager.isFeeTokenAllowed(address(token)));
        manager.setRouter(newRouter);
        assertEq(manager.router(), newRouter);
        vm.stopPrank();
    }

    function test_RevertWhen_StrangerUpdatesConfiguration() public {
        vm.startPrank(stranger);
        vm.expectRevert();
        manager.setDestinationChainAllowed(SEPOLIA_SELECTOR, false);
        vm.expectRevert();
        manager.setSenderAllowed(FUJI_SELECTOR, stranger, true);
        vm.expectRevert();
        manager.setRouter(stranger);
        vm.expectRevert();
        manager.pause();
        vm.stopPrank();
    }

    function test_RevertWhen_ZeroValues() public {
        vm.startPrank(owner);
        vm.expectRevert(CCIPManager.ZeroAddress.selector);
        manager.setRouter(address(0));
        vm.expectRevert(CCIPManager.ZeroChainSelector.selector);
        manager.setDestinationChainAllowed(0, true);
        vm.expectRevert(CCIPManager.ZeroAddress.selector);
        manager.setSenderAllowed(FUJI_SELECTOR, address(0), true);
        vm.stopPrank();
    }

    function test_PauseUnpause() public {
        vm.prank(owner);
        manager.pause();
        assertTrue(manager.paused());
        vm.prank(owner);
        manager.unpause();
        assertFalse(manager.paused());
    }
}
