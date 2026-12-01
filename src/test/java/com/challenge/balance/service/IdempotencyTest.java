package com.challenge.balance.service;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.challenge.balance.domain.BalanceException;
import com.challenge.balance.support.Concurrently;
import java.util.ArrayList;
import java.util.List;
import org.junit.jupiter.api.Test;

class IdempotencyTest extends ServiceTestBase {

    @Test
    void repeatedCreditIsAppliedOnce() {
        account("A", 1_000);
        service.credit("A", 100, "TX-1");
        service.credit("A", 100, "TX-1");
        service.credit("A", 100, "TX-1");
        assertThat(service.getBalance("A")).isEqualTo(1_100);
        assertThat(service.history("A")).hasSize(1);
    }

    @Test
    void repeatedDebitIsAppliedOnce() {
        account("A", 1_000);
        service.debit("A", 100, "TX-1");
        service.debit("A", 100, "TX-1");
        service.debit("A", 100, "TX-1");
        assertThat(service.getBalance("A")).isEqualTo(900);
    }

    @Test
    void repeatedTransferIsAppliedOnce() {
        account("A", 1_000);
        account("B", 500);
        service.transfer("A", "B", 300, "TX-1");
        service.transfer("A", "B", 300, "TX-1");
        service.transfer("A", "B", 300, "TX-1");
        assertThat(service.getBalance("A")).isEqualTo(700);
        assertThat(service.getBalance("B")).isEqualTo(800);
    }

    @Test
    void differentTransactionIdsAreIndependent() {
        account("A", 0);
        service.credit("A", 10, "TX-1");
        service.credit("A", 10, "TX-2");
        assertThat(service.getBalance("A")).isEqualTo(20);
    }

    @Test
    void rejectedDebitReplaysTheSameRejectionEvenIfFundsArriveLater() {
        account("A", 1_000);
        assertThatThrownBy(() -> service.debit("A", 5_000, "TX-1"))
                .isInstanceOf(BalanceException.InsufficientFunds.class);

        service.credit("A", 10_000, "TX-2");        // now the debit WOULD fit...

        assertThatThrownBy(() -> service.debit("A", 5_000, "TX-1"))     // ...but a retry must not flip the outcome
                .isInstanceOf(BalanceException.InsufficientFunds.class);
        assertThat(service.getBalance("A")).isEqualTo(11_000);
    }

    @Test
    void reusingATransactionIdWithADifferentPayloadIsAConflict() {
        account("A", 1_000);
        account("B", 1_000);
        service.credit("A", 100, "TX-1");

        assertThatThrownBy(() -> service.credit("A", 200, "TX-1")).isInstanceOf(BalanceException.IdempotencyConflict.class);
        assertThatThrownBy(() -> service.credit("B", 100, "TX-1")).isInstanceOf(BalanceException.IdempotencyConflict.class);
        assertThatThrownBy(() -> service.debit("A", 100, "TX-1")).isInstanceOf(BalanceException.IdempotencyConflict.class);
        assertThat(service.getBalance("A")).isEqualTo(1_100);
    }

    @Test
    void concurrentDuplicateCreditsAreAppliedExactlyOnce() throws Exception {
        account("A", 1_000);
        List<Runnable> tasks = new ArrayList<>();
        for (int i = 0; i < 300; i++) {
            tasks.add(() -> service.credit("A", 100, "TX-DUP"));
        }
        assertThat(Concurrently.runAll(tasks)).isEmpty();
        assertThat(service.getBalance("A")).isEqualTo(1_100);
        assertThat(service.history("A")).hasSize(1);
    }

    @Test
    void concurrentDuplicateTransfersAreAppliedExactlyOnce() throws Exception {
        account("A", 1_000);
        account("B", 0);
        List<Runnable> tasks = new ArrayList<>();
        for (int i = 0; i < 300; i++) {
            tasks.add(() -> service.transfer("A", "B", 250, "TX-DUP"));
        }
        assertThat(Concurrently.runAll(tasks)).isEmpty();
        assertThat(service.getBalance("A")).isEqualTo(750);
        assertThat(service.getBalance("B")).isEqualTo(250);
        assertThat(service.audit().consistent()).isTrue();
    }

    @Test
    void concurrentDuplicatesOfARejectedDebitAllSeeTheSameRejection() throws Exception {
        account("A", 100);
        List<Runnable> tasks = new ArrayList<>();
        for (int i = 0; i < 300; i++) {
            tasks.add(() -> service.debit("A", 5_000, "TX-DUP"));
        }
        List<Throwable> failures = Concurrently.runAll(tasks);
        assertThat(failures).hasSize(300)
                .allSatisfy(f -> assertThat(f).isInstanceOf(BalanceException.InsufficientFunds.class));
        assertThat(service.getBalance("A")).isEqualTo(100);
    }

    @Test
    void concurrentRequestsReusingOneIdWithDifferentPayloadsApplyExactlyOne() throws Exception {
        account("A", 1_000);
        List<Runnable> tasks = new ArrayList<>();
        for (int i = 0; i < 100; i++) {
            tasks.add(() -> service.credit("A", 100, "TX-X"));
            tasks.add(() -> service.credit("A", 200, "TX-X"));
        }
        List<Throwable> failures = Concurrently.runAll(tasks);

        assertThat(service.history("A")).hasSize(1);                       // exactly one payload won
        assertThat(service.getBalance("A")).isIn(1_100L, 1_200L);
        assertThat(failures).hasSize(100)                                  // every loser got a conflict
                .allSatisfy(f -> assertThat(f).isInstanceOf(BalanceException.IdempotencyConflict.class));
    }
}