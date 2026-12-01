package com.challenge.balance.service;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.challenge.balance.domain.BalanceException;
import com.challenge.balance.domain.LedgerEntry;
import java.math.BigInteger;
import java.util.List;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.NullAndEmptySource;
import org.junit.jupiter.params.provider.ValueSource;

class BalanceServiceTest extends ServiceTestBase {

    @Test
    void creditIncreasesBalance() {
        account("A", 1_000);
        service.credit("A", 500, "TX-1");
        assertThat(service.getBalance("A")).isEqualTo(1_500);
    }

    @Test
    void debitDecreasesBalance() {
        account("A", 1_000);
        service.debit("A", 700, "TX-1");
        assertThat(service.getBalance("A")).isEqualTo(300);
    }

    @Test
    void debitBeyondBalanceFailsAndLeavesBalanceUntouched() {
        account("A", 1_000);
        assertThatThrownBy(() -> service.debit("A", 1_200, "TX-1"))
                .isInstanceOf(BalanceException.InsufficientFunds.class);
        assertThat(service.getBalance("A")).isEqualTo(1_000);
    }

    @Test
    void debitOfTheEntireBalanceIsAllowed() {
        account("A", 1_000);
        service.debit("A", 1_000, "TX-1");
        assertThat(service.getBalance("A")).isZero();
    }

    @Test
    void transferMovesMoneyFromSourceToDestination() {
        account("A", 1_000);
        account("B", 500);
        service.transfer("A", "B", 300, "TX-1");
        assertThat(service.getBalance("A")).isEqualTo(700);
        assertThat(service.getBalance("B")).isEqualTo(800);
    }

    @Test
    void transferWithInsufficientFundsChangesNothing() {
        account("A", 100);
        account("B", 500);
        assertThatThrownBy(() -> service.transfer("A", "B", 300, "TX-1"))
                .isInstanceOf(BalanceException.InsufficientFunds.class);
        assertThat(service.getBalance("A")).isEqualTo(100);
        assertThat(service.getBalance("B")).isEqualTo(500);
    }

    @Test
    void transferToUnknownDestinationChangesNothingAndDoesNotBurnTheTransactionId() {
        account("A", 1_000);
        assertThatThrownBy(() -> service.transfer("A", "B", 100, "TX-1"))
                .isInstanceOf(BalanceException.UnknownAccount.class);
        assertThat(service.getBalance("A")).isEqualTo(1_000);

        account("B", 0);
        service.transfer("A", "B", 100, "TX-1");          // same id is still usable
        assertThat(service.getBalance("A")).isEqualTo(900);
        assertThat(service.getBalance("B")).isEqualTo(100);
    }

    @ParameterizedTest
    @ValueSource(longs = {0, -1, Long.MIN_VALUE})
    void nonPositiveAmountsAreRejectedEverywhere(long amount) {
        account("A", 1_000);
        account("B", 1_000);
        assertThatThrownBy(() -> service.credit("A", amount, "TX-1")).isInstanceOf(BalanceException.InvalidAmount.class);
        assertThatThrownBy(() -> service.debit("A", amount, "TX-2")).isInstanceOf(BalanceException.InvalidAmount.class);
        assertThatThrownBy(() -> service.transfer("A", "B", amount, "TX-3")).isInstanceOf(BalanceException.InvalidAmount.class);
        assertThat(service.getBalance("A")).isEqualTo(1_000);
        assertThat(service.getBalance("B")).isEqualTo(1_000);
    }

    @Test
    void unknownAccountsAreRejected() {
        account("A", 1_000);
        assertThatThrownBy(() -> service.credit("X", 1, "TX-1")).isInstanceOf(BalanceException.UnknownAccount.class);
        assertThatThrownBy(() -> service.debit("X", 1, "TX-2")).isInstanceOf(BalanceException.UnknownAccount.class);
        assertThatThrownBy(() -> service.getBalance("X")).isInstanceOf(BalanceException.UnknownAccount.class);
        assertThatThrownBy(() -> service.transfer("X", "A", 1, "TX-3")).isInstanceOf(BalanceException.UnknownAccount.class);
        assertThatThrownBy(() -> service.transfer("A", "X", 1, "TX-4")).isInstanceOf(BalanceException.UnknownAccount.class);
    }

    @Test
    void sameAccountTransferIsRejectedAndDoesNotBurnTheTransactionId() {
        account("A", 1_000);
        assertThatThrownBy(() -> service.transfer("A", "A", 100, "TX-1"))
                .isInstanceOf(BalanceException.SameAccountTransfer.class);
        assertThat(service.getBalance("A")).isEqualTo(1_000);

        service.credit("A", 1, "TX-1");
        assertThat(service.getBalance("A")).isEqualTo(1_001);
    }

    @ParameterizedTest
    @NullAndEmptySource
    @ValueSource(strings = {" ", "has space", "a/b", "quote\""})
    void malformedIdentifiersAreRejected(String id) {
        account("A", 1_000);
        assertThatThrownBy(() -> service.credit("A", 1, id)).isInstanceOf(BalanceException.InvalidIdentifier.class);
        assertThatThrownBy(() -> service.credit(id, 1, "TX-1")).isInstanceOf(BalanceException.InvalidIdentifier.class);
    }

    @Test
    void creditThatWouldOverflowIsRejected() {
        account("A", Long.MAX_VALUE);
        assertThatThrownBy(() -> service.credit("A", 1, "TX-1")).isInstanceOf(BalanceException.BalanceOverflow.class);
        assertThat(service.getBalance("A")).isEqualTo(Long.MAX_VALUE);
    }

    @Test
    void transferThatWouldOverflowTheDestinationLeavesTheSourceUntouched() {
        account("A", 100);
        account("B", Long.MAX_VALUE);
        assertThatThrownBy(() -> service.transfer("A", "B", 1, "TX-1"))
                .isInstanceOf(BalanceException.BalanceOverflow.class);
        assertThat(service.getBalance("A")).isEqualTo(100);
        assertThat(service.audit().consistent()).isTrue();
    }

    @Test
    void duplicateAndNegativeAccountCreationAreRejected() {
        account("A", 0);
        assertThatThrownBy(() -> service.createAccount("A", 5)).isInstanceOf(BalanceException.DuplicateAccount.class);
        assertThatThrownBy(() -> service.createAccount("B", -1)).isInstanceOf(BalanceException.InvalidAmount.class);
    }

    @Test
    void journalAndAuditReflectEveryAppliedOperation() {
        account("A", 1_000);
        account("B", 500);
        service.credit("A", 100, "TX-1");
        service.debit("A", 50, "TX-2");
        service.transfer("A", "B", 300, "TX-3");

        List<LedgerEntry> history = service.history("A");
        assertThat(history).extracting(LedgerEntry::balanceAfter).containsExactly(1_100L, 1_050L, 750L);
        assertThat(history).extracting(LedgerEntry::sequence).containsExactly(1L, 2L, 3L);
        assertThat(service.history("B")).hasSize(1);

        var report = service.audit();
        assertThat(report.violations()).isEmpty();
        assertThat(report.consistent()).isTrue();
        assertThat(report.totalBalance()).isEqualTo(BigInteger.valueOf(1_550));
    }
}