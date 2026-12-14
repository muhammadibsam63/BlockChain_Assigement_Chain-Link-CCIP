// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { CCIPTestBase } from "./helpers/CCIPTestBase.sol";
import { CrossChainToken } from "../src/CrossChainToken.sol";

contract CrossChainTokenTest is CCIPTestBase {
    function test_Deployment() public view {
        assertEq(token.name(), "Cross Chain Token");
        assertEq(token.symbol(), "CCT");
        assertEq(token.decimals(), 18);
        assertEq(token.maxSupply(), 1_000_000 ether);
        assertEq(token.totalSupply(), 10_000 ether);
        assertEq(token.owner(), owner);
    }

    function test_OwnerCanMint() public {
        vm.prank(owner);
        token.mint(user, 50 ether);
        assertEq(token.balanceOf(user), 150 ether);
    }

    function test_AuthorizedMinterCanMint_PoolSimulation() public {
        address pool = makeAddr("burnMintPool");
        vm.prank(owner);
        token.setMinterAuthorized(pool, true);
        assertTrue(token.authorizedMinters(pool));

        vm.prank(pool);
        token.mint(user, 25 ether);
        assertEq(token.balanceOf(user), 125 ether);

        vm.prank(owner);
        token.setMinterAuthorized(pool, false);
        vm.prank(pool);
        vm.expectRevert(abi.encodeWithSelector(CrossChainToken.NotAuthorizedToMint.selector, pool));
        token.mint(user, 1 ether);
    }

    function test_RevertWhen_StrangerMints() public {
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(CrossChainToken.NotAuthorizedToMint.selector, stranger));
        token.mint(stranger, 1 ether);
    }

    function test_RevertWhen_MintExceedsCap() public {
        vm.prank(owner);
        vm.expectRevert(
            abi.encodeWithSelector(
                CrossChainToken.MaxSupplyExceeded.selector, 10_000 ether + 1_000_000 ether, 1_000_000 ether
            )
        );
        token.mint(user, 1_000_000 ether);
    }

    function test_BurnAndBurnFrom() public {
        vm.prank(user);
        token.burn(10 ether);
        assertEq(token.balanceOf(user), 90 ether);

        address pool = makeAddr("pool");
        vm.prank(user);
        token.approve(pool, 5 ether);
        vm.prank(pool);
        token.burnFrom(user, 5 ether);
        assertEq(token.balanceOf(user), 85 ether);
        assertEq(token.totalSupply(), 10_000 ether - 15 ether);
    }

    function test_PauseBlocksTransfers() public {
        vm.prank(owner);
        token.pause();
        vm.prank(user);
        vm.expectRevert();
        token.transfer(stranger, 1 ether);

        vm.prank(owner);
        token.unpause();
        vm.prank(user);
        token.transfer(stranger, 1 ether);
        assertEq(token.balanceOf(stranger), 1 ether);
    }

    function test_OnlyOwnerAdmin() public {
        vm.startPrank(stranger);
        vm.expectRevert();
        token.setMinterAuthorized(stranger, true);
        vm.expectRevert();
        token.pause();
        vm.stopPrank();
    }
}
