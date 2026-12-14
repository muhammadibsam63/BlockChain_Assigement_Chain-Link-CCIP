// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { CCIPManager } from "../../src/CCIPManager.sol";
import { CCIPSender } from "../../src/CCIPSender.sol";
import { CCIPReceiver } from "../../src/CCIPReceiver.sol";
import { CrossChainToken } from "../../src/CrossChainToken.sol";
import { MockCCIPRouter } from "../../mocks/MockCCIPRouter.sol";

/// @notice Shared deployment fixture: mock router + LINK stand-in + manager +
///         sender + receiver, fully allowlisted for a Fuji -> Sepolia lane.
/// @dev Chain selectors are the real CCIP selectors (CCIP Directory):
///      Avalanche Fuji = 14767482510784806043,
///      Ethereum Sepolia = 16015286601757825753.
///      No live network is touched; the mock router simulates delivery.
abstract contract CCIPTestBase is Test {
    uint64 internal constant FUJI_SELECTOR = 14767482510784806043;
    uint64 internal constant SEPOLIA_SELECTOR = 16015286601757825753;
    uint256 internal constant FEE = 0.01 ether;

    MockCCIPRouter internal router;
    CrossChainToken internal link; // LINK stand-in for local tests
    CrossChainToken internal token; // CCIP-enabled token stand-in
    CCIPManager internal manager;
    CCIPSender internal sender;
    CCIPReceiver internal receiver;

    address internal owner = makeAddr("owner");
    address internal user = makeAddr("user");
    address internal stranger = makeAddr("stranger");

    function setUp() public virtual {
        vm.startPrank(owner);
        router = new MockCCIPRouter(FUJI_SELECTOR);
        router.setFee(FEE);
        router.setSupportedChain(SEPOLIA_SELECTOR, true);

        link = new CrossChainToken("Chainlink Token (mock)", "LINK", 1_000_000 ether, 10_000 ether, owner);
        token = new CrossChainToken("Cross Chain Token", "CCT", 1_000_000 ether, 10_000 ether, owner);

        manager = new CCIPManager(address(router), address(link));
        sender = new CCIPSender(address(manager));
        receiver = new CCIPReceiver(address(router), address(manager));

        // Lane configuration (what ConfigureCCIP.s.sol does on testnets).
        manager.setDestinationChainAllowed(SEPOLIA_SELECTOR, true);
        manager.setSourceChainAllowed(FUJI_SELECTOR, true);
        manager.setReceiverAllowed(SEPOLIA_SELECTOR, address(receiver), true);
        manager.setSenderAllowed(FUJI_SELECTOR, address(sender), true);

        // Fund the user with native token, LINK and CCT.
        link.transfer(user, 100 ether);
        token.transfer(user, 100 ether);
        vm.stopPrank();

        vm.deal(user, 10 ether);
        vm.deal(owner, 10 ether);
    }

    function _approveLinkFee() internal {
        vm.prank(user);
        link.approve(address(sender), FEE);
    }
}
