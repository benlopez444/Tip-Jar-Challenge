// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {TipJarV2} from "../src/TipJarV2.sol";
import {MockUSDC} from "../src/MockUSDC.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

/// @dev Malicious creator that tries to re-enter withdraw() when it receives ETH
contract ReentrantCreator {
    TipJarV2 public jar;
    bool public reentryBlocked;

    constructor(TipJarV2 _jar) {
        jar = _jar;
    }

    function register() external {
        jar.registerCreator();
    }

    function attack() external {
        jar.withdraw(address(0));
    }

    receive() external payable {
        // try to withdraw again while the first withdraw is still running
        try jar.withdraw(address(0)) {
            reentryBlocked = false;
        } catch {
            reentryBlocked = true;
        }
    }
}

contract TipJarV2Test is Test {
    TipJarV2 jar;
    MockUSDC usdc;

    address owner = address(this);
    address creator = makeAddr("creator");
    address tipper = makeAddr("tipper");
    address rando = makeAddr("rando");

    uint256 constant MIN_TIP = 0.001 ether;

    function setUp() public {
        jar = new TipJarV2(MIN_TIP);
        usdc = new MockUSDC();
        jar.setAllowedToken(address(usdc), true);

        vm.prank(creator);
        jar.registerCreator();

        vm.deal(tipper, 10 ether);
        usdc.mint(tipper, 1_000e6); // 1,000 mUSDC
    }

    // ---------------- happy paths ----------------

    function test_TipETHAndWithdraw() public {
        vm.prank(tipper);
        jar.tipETH{value: 1 ether}(creator);

        assertEq(jar.balances(creator, address(0)), 1 ether);
        assertEq(jar.totalTipped(tipper, address(0)), 1 ether);

        uint256 before = creator.balance;
        vm.prank(creator);
        jar.withdraw(address(0));

        assertEq(creator.balance - before, 1 ether);
        assertEq(jar.balances(creator, address(0)), 0);
        assertEq(address(jar).balance, 0);
    }

    function test_TipTokenAndWithdraw() public {
        vm.startPrank(tipper);
        usdc.approve(address(jar), 25e6);
        jar.tipToken(creator, address(usdc), 25e6);
        vm.stopPrank();

        assertEq(jar.balances(creator, address(usdc)), 25e6);

        vm.prank(creator);
        jar.withdraw(address(usdc));

        assertEq(usdc.balanceOf(creator), 25e6);
        assertEq(usdc.balanceOf(address(jar)), 0);
    }

    function test_BalancesAreSeparatePerCreator() public {
        address creator2 = makeAddr("creator2");
        vm.prank(creator2);
        jar.registerCreator();

        vm.startPrank(tipper);
        jar.tipETH{value: 1 ether}(creator);
        jar.tipETH{value: 2 ether}(creator2);
        vm.stopPrank();

        assertEq(jar.balances(creator, address(0)), 1 ether);
        assertEq(jar.balances(creator2, address(0)), 2 ether);
    }

    function test_EmitsTippedEvent() public {
        vm.expectEmit(true, true, true, true);
        emit TipJarV2.Tipped(tipper, creator, address(0), 1 ether);
        vm.prank(tipper);
        jar.tipETH{value: 1 ether}(creator);
    }

    // ---------------- failure / edge cases ----------------

    function test_RevertWhen_TipUnregisteredCreator() public {
        vm.prank(tipper);
        vm.expectRevert(TipJarV2.NotACreator.selector);
        jar.tipETH{value: 1 ether}(rando);
    }

    function test_RevertWhen_TipBelowMinimum() public {
        vm.prank(tipper);
        vm.expectRevert(TipJarV2.TipTooSmall.selector);
        jar.tipETH{value: MIN_TIP - 1}(creator);
    }

    function test_RevertWhen_TipZeroETH() public {
        vm.prank(tipper);
        vm.expectRevert(TipJarV2.TipTooSmall.selector);
        jar.tipETH{value: 0}(creator);
    }

    function test_RevertWhen_TokenNotAllowed() public {
        MockUSDC fake = new MockUSDC();
        fake.mint(tipper, 100e6);
        vm.startPrank(tipper);
        fake.approve(address(jar), 100e6);
        vm.expectRevert(TipJarV2.TokenNotAllowed.selector);
        jar.tipToken(creator, address(fake), 100e6);
        vm.stopPrank();
    }

    function test_RevertWhen_TokenTipWithoutApproval() public {
        vm.prank(tipper);
        vm.expectRevert(); // ERC20InsufficientAllowance
        jar.tipToken(creator, address(usdc), 10e6);
    }

    function test_RevertWhen_TokenTipZero() public {
        vm.prank(tipper);
        vm.expectRevert(TipJarV2.ZeroAmount.selector);
        jar.tipToken(creator, address(usdc), 0);
    }

    function test_RevertWhen_WithdrawWithNoBalance() public {
        vm.prank(creator);
        vm.expectRevert(TipJarV2.NothingToWithdraw.selector);
        jar.withdraw(address(0));
    }

    function test_RevertWhen_WithdrawTwice() public {
        vm.prank(tipper);
        jar.tipETH{value: 1 ether}(creator);

        vm.startPrank(creator);
        jar.withdraw(address(0));
        vm.expectRevert(TipJarV2.NothingToWithdraw.selector);
        jar.withdraw(address(0));
        vm.stopPrank();
    }

    function test_RevertWhen_RegisterTwice() public {
        vm.prank(creator);
        vm.expectRevert(TipJarV2.AlreadyRegistered.selector);
        jar.registerCreator();
    }

    function test_RevertWhen_NonOwnerSetsAllowedToken() public {
        vm.prank(rando);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, rando));
        jar.setAllowedToken(address(usdc), false);
    }

    function test_OwnerCannotTakeCreatorFunds() public {
        vm.prank(tipper);
        jar.tipETH{value: 1 ether}(creator);

        // owner has no balance of their own, so withdraw reverts
        vm.expectRevert(TipJarV2.NothingToWithdraw.selector);
        jar.withdraw(address(0));
        assertEq(jar.balances(creator, address(0)), 1 ether);
    }

    // ---------------- security: reentrancy ----------------

    function test_ReentrancyAttackFails() public {
        ReentrantCreator attacker = new ReentrantCreator(jar);
        attacker.register();

        // the attacker and an honest creator both have funds in the jar
        vm.startPrank(tipper);
        jar.tipETH{value: 1 ether}(address(attacker));
        jar.tipETH{value: 5 ether}(creator);
        vm.stopPrank();

        attacker.attack();

        assertTrue(attacker.reentryBlocked(), "re-entry should be blocked");
        assertEq(address(attacker).balance, 1 ether, "attacker only gets their own 1 ETH");
        assertEq(jar.balances(creator, address(0)), 5 ether, "honest creator untouched");
        assertEq(address(jar).balance, 5 ether);
    }

    // ---------------- fuzz ----------------

    function testFuzz_TipsAddUp(uint96 a, uint96 b) public {
        a = uint96(bound(a, MIN_TIP, 1_000 ether));
        b = uint96(bound(b, MIN_TIP, 1_000 ether));
        vm.deal(tipper, uint256(a) + b);

        vm.startPrank(tipper);
        jar.tipETH{value: a}(creator);
        jar.tipETH{value: b}(creator);
        vm.stopPrank();

        assertEq(jar.balances(creator, address(0)), uint256(a) + b);
        assertEq(address(jar).balance, uint256(a) + b);
    }
}
