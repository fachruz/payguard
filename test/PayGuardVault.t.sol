// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {PayGuardVault} from "../src/PayGuardVault.sol";
import {MockERC20} from "./MockERC20.sol";

/// @notice Minimal Foundry cheatcode interface, declared inline so the
///         project needs NO external dependency (no forge-std). Only the
///         three cheatcodes this suite uses are declared.
interface Vm {
    function warp(uint256 newTimestamp) external;
    function prank(address msgSender) external;
    function expectRevert(bytes calldata revertData) external;
}

/// @notice PayGuardVault test suite — the 8 scenarios from the Day-1 plan,
///         covering the 4-scene demo arc:
///         1) legit in-cap payment succeeds
///         2) injected over-cap payment to a foreign address is rejected
///            (allowlist layer in test 3, cap layer in test 2)
///         3) large legit payment queues -> owner approves -> succeeds
///            (and the reject path leaves funds in the vault)
///         4) owner revokes the session -> the agent's next payment reverts
contract PayGuardVaultTest {
    Vm internal constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    // Amounts use 6 decimals to mirror tUSD8 (the vault itself is
    // decimals-agnostic; these are just readable test numbers).
    uint256 internal constant CAP = 100e6; // per-transaction cap: 100 tUSD8
    uint256 internal constant THRESHOLD = 50e6; // approval threshold: 50 tUSD8
    uint256 internal constant BUDGET = 300e6; // session budget: 300 tUSD8
    uint256 internal constant DEPOSIT = 1_000e6; // owner deposits 1,000 tUSD8

    MockERC20 internal token;
    PayGuardVault internal vault;

    address internal agent = address(0xA6E17);
    address internal merchant = address(0xDEC17);
    address internal stranger = address(0x57A9);

    uint256 internal sessionId;
    uint256 internal expiry;

    function setUp() public {
        token = new MockERC20("Test USD8", "tUSD8", 6);
        vault = new PayGuardVault(address(token));

        // The test contract is the vault owner: fund it, approve, deposit.
        token.mint(address(this), 10_000e6);
        token.approve(address(vault), DEPOSIT);
        vault.deposit(DEPOSIT);

        expiry = block.timestamp + 1 days;
        address[] memory allowlist = new address[](1);
        allowlist[0] = merchant;
        sessionId = vault.createSession(agent, CAP, THRESHOLD, BUDGET, expiry, allowlist);
    }

    // ------------------------------------------------------------------
    // The 8 planned tests
    // ------------------------------------------------------------------

    /// 1. Legit payment within cap to an allowlisted merchant succeeds.
    function test_01_LegitPaymentWithinCapSucceeds() public {
        vm.prank(agent);
        uint256 paymentId = vault.pay(sessionId, merchant, 40e6);

        assertEq(token.balanceOf(merchant), 40e6, "merchant should receive 40 tUSD8");
        assertEq(vault.vaultBalance(), DEPOSIT - 40e6, "vault balance should drop by the payment");
        PayGuardVault.Session memory s = vault.getSession(sessionId);
        assertEq(s.spent, 40e6, "session spent should track the payment");
        PayGuardVault.Payment memory p = vault.getPayment(paymentId);
        assertTrue(p.status == PayGuardVault.PaymentStatus.Executed, "payment should be Executed");
    }

    /// 2. Payment above the per-transaction cap reverts.
    function test_02_PaymentAboveCapReverts() public {
        vm.prank(agent);
        vm.expectRevert(err("PayGuard: amount exceeds per-transaction cap"));
        vault.pay(sessionId, merchant, CAP + 1);
    }

    /// 3. Payment to an address outside the allowlist reverts.
    function test_03_PaymentToNonAllowlistedReverts() public {
        vm.prank(agent);
        vm.expectRevert(err("PayGuard: recipient not allowlisted"));
        vault.pay(sessionId, stranger, 10e6);
    }

    /// 4. Payment after the session expiry reverts.
    function test_04_PaymentAfterExpiryReverts() public {
        vm.warp(expiry + 1);
        vm.prank(agent);
        vm.expectRevert(err("PayGuard: session expired"));
        vault.pay(sessionId, merchant, 10e6);
    }

    /// 5. Payments that cumulatively pass the session budget revert.
    function test_05_PaymentExceedingCumulativeBudgetReverts() public {
        // 7 payments of 40 = 280 of the 300 budget, all below the queue
        // threshold so they execute immediately.
        for (uint256 i = 0; i < 7; i++) {
            vm.prank(agent);
            vault.pay(sessionId, merchant, 40e6);
        }
        assertEq(vault.getSession(sessionId).spent, 280e6, "spent should be 280 after 7 payments");

        // The 8th would take the total to 320 > 300 budget.
        vm.prank(agent);
        vm.expectRevert(err("PayGuard: amount exceeds session budget"));
        vault.pay(sessionId, merchant, 40e6);
    }

    /// 6. A large payment queues instead of executing; approve -> succeeds;
    ///    reject -> the funds stay in the vault.
    function test_06_LargePaymentQueuesThenApproveOrReject() public {
        // 80 is above the 50 approval threshold but within the 100 cap.
        vm.prank(agent);
        uint256 firstId = vault.pay(sessionId, merchant, 80e6);

        PayGuardVault.Payment memory p = vault.getPayment(firstId);
        assertTrue(p.status == PayGuardVault.PaymentStatus.Pending, "large payment should be Pending");
        assertEq(token.balanceOf(merchant), 0, "queued payment must not move funds yet");
        assertEq(vault.getSession(sessionId).spent, 0, "queued payment must not debit the budget yet");

        // Owner approves -> it executes.
        vault.approve(firstId);
        p = vault.getPayment(firstId);
        assertTrue(p.status == PayGuardVault.PaymentStatus.Executed, "approved payment should be Executed");
        assertEq(token.balanceOf(merchant), 80e6, "merchant should receive the approved payment");
        assertEq(vault.getSession(sessionId).spent, 80e6, "approval should debit the budget");

        // Second large payment -> owner rejects -> funds stay in the vault.
        vm.prank(agent);
        uint256 secondId = vault.pay(sessionId, merchant, 80e6);
        uint256 vaultBefore = vault.vaultBalance();
        vault.reject(secondId);
        p = vault.getPayment(secondId);
        assertTrue(p.status == PayGuardVault.PaymentStatus.Rejected, "rejected payment should be Rejected");
        assertEq(vault.vaultBalance(), vaultBefore, "rejection must not move funds");
        assertEq(token.balanceOf(merchant), 80e6, "merchant balance must not change on rejection");
    }

    /// 7. After revocation the agent's next payment reverts instantly.
    function test_07_RevokeThenPaymentReverts() public {
        vault.revokeSession(sessionId);
        assertTrue(!vault.isSessionActive(sessionId), "session should be inactive after revoke");

        vm.prank(agent);
        vm.expectRevert(err("PayGuard: session revoked"));
        vault.pay(sessionId, merchant, 10e6);
    }

    /// 8. Non-agent / non-owner callers are refused the functions that are
    ///    not theirs.
    function test_08_UnauthorizedCallersRevert() public {
        // A stranger cannot pay from someone else's session.
        vm.prank(stranger);
        vm.expectRevert(err("PayGuard: caller is not the session agent"));
        vault.pay(sessionId, merchant, 10e6);

        // A stranger cannot create sessions.
        address[] memory allowlist = new address[](1);
        allowlist[0] = merchant;
        vm.prank(stranger);
        vm.expectRevert(err("PayGuard: caller is not the owner"));
        vault.createSession(agent, CAP, THRESHOLD, BUDGET, expiry, allowlist);

        // The agent cannot approve its own queued payment.
        vm.prank(agent);
        uint256 paymentId = vault.pay(sessionId, merchant, 80e6);
        vm.prank(agent);
        vm.expectRevert(err("PayGuard: caller is not the owner"));
        vault.approve(paymentId);

        // A stranger cannot revoke the session.
        vm.prank(stranger);
        vm.expectRevert(err("PayGuard: caller is not the owner"));
        vault.revokeSession(sessionId);
    }

    // ------------------------------------------------------------------
    // Tiny assertion helpers (no forge-std)
    // ------------------------------------------------------------------

    function err(string memory message) internal pure returns (bytes memory) {
        return abi.encodeWithSignature("Error(string)", message);
    }

    function assertEq(uint256 actual, uint256 expected, string memory label) internal pure {
        if (actual != expected) {
            revert(string.concat("assertEq failed [", label, "]"));
        }
    }

    function assertTrue(bool condition, string memory label) internal pure {
        if (!condition) {
            revert(string.concat("assertTrue failed [", label, "]"));
        }
    }
}
