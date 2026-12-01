package com.challenge.balance.service;

import static org.assertj.core.api.Assertions.assertThat;
import static org.junit.jupiter.api.Assertions.assertTimeoutPreemptively;

import com.challenge.balance.domain.BalanceException;
import com.challenge.balance.support.Concurrently;
import java.math.BigInteger;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Random;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import org.junit.jupiter.api.RepeatedTest;
import org.junit.jupiter.api.Test;

class ConcurrencyTest extends ServiceTestBase {

    private void assertHealthy() {
        var report = service.audit();
        assertThat(report.violations()).isEmpty();
        assertThat(report.consistent()).isTrue();
    }

    /** The scenario from the task: only one of two competing 700-debits on a 1000 balance may win. */
    @RepeatedTest(200)
    void twoConcurrentDebitsOnTheSameAccountOnlyOneSucceeds() throws Exception {
        account("A", 1_000);
        List<Runnable> tasks = new ArrayList<>();
        tasks.add(() -> service.debit("A", 700, "TX-1"));
        tasks.add(() -> service.debit("A", 700, "TX-2"));

        List<Throwable> failures = Concurrently.runAll(tasks);

        assertThat(failures).hasSize(1);
        assertThat(failures.get(0)).isInstanceOf(BalanceException.InsufficientFunds.class);
        assertThat(service.getBalance("A")).isEqualTo(300);
    }

    @Test
    void thousandMixedOperationsOnOneAccountProduceTheExactExpectedBalance() throws Exception {
        account("A", 100_000);
        List<Runnable> tasks = new ArrayList<>();
        for (int i = 0; i < 400; i++) {
            String tx = "CR-" + i;
            tasks.add(() -> service.credit("A", 100, tx));      // +40,000
        }
        for (int i = 0; i < 600; i++) {
            String tx = "DB-" + i;
            tasks.add(() -> service.debit("A", 50, tx));        // -30,000
        }
        Collections.shuffle(tasks, new Random(7));

        assertThat(Concurrently.runAll(tasks)).isEmpty();
        assertThat(service.getBalance("A")).isEqualTo(110_000);   // no lost update
        assertThat(service.history("A")).hasSize(1_000);
        assertHealthy();
    }

    @Test
    void balanceNeverGoesNegativeUnderContention() throws Exception {
        account("A", 1_000);
        List<Runnable> tasks = new ArrayList<>();
        for (int i = 0; i < 300; i++) {
            String tx = "DB-" + i;
            tasks.add(() -> service.debit("A", 7, tx));
        }
        List<Throwable> failures = Concurrently.runAll(tasks);

        assertThat(failures).hasSize(300 - 142)                    // floor(1000 / 7) = 142 debits fit
                .allSatisfy(f -> assertThat(f).isInstanceOf(BalanceException.InsufficientFunds.class));
        assertThat(service.getBalance("A")).isEqualTo(1_000 - 142 * 7);
        assertHealthy();
    }

    @Test
    void manyAccountsWithRandomConcurrentTransfersConserveMoney() throws Exception {
        final int accounts = 20;
        for (int i = 0; i < accounts; i++) {
            account("acc-" + i, 10_000);
        }
        Random rnd = new Random(42);
        List<Runnable> tasks = new ArrayList<>();
        for (int i = 0; i < 5_000; i++) {
            int s = rnd.nextInt(accounts);
            int d = (s + 1 + rnd.nextInt(accounts - 1)) % accounts;
            long amount = 1 + rnd.nextInt(500);
            String tx = "TX-" + i;
            tasks.add(() -> service.transfer("acc-" + s, "acc-" + d, amount, tx));
        }
        List<Throwable> failures = Concurrently.runAll(tasks);

        assertThat(failures).allSatisfy(f -> assertThat(f).isInstanceOf(BalanceException.InsufficientFunds.class));
        long sum = 0;
        for (int i = 0; i < accounts; i++) {
            long b = service.getBalance("acc-" + i);
            assertThat(b).isNotNegative();
            sum += b;
        }
        assertThat(sum).isEqualTo(accounts * 10_000L);              // money is neither created nor destroyed
        assertThat(service.audit().totalBalance()).isEqualTo(BigInteger.valueOf(accounts * 10_000L));
        assertHealthy();
    }

    @Test
    void opposingTransfersBetweenTheSameTwoAccountsNeverDeadlock() {
        account("A", 1_000_000);
        account("B", 1_000_000);
        assertTimeoutPreemptively(Duration.ofSeconds(30), () -> {
            List<Runnable> tasks = new ArrayList<>();
            for (int i = 0; i < 1_000; i++) {
                String tx = "TX-" + i;
                tasks.add((i % 2 == 0)
                        ? () -> service.transfer("A", "B", 1, tx)
                        : () -> service.transfer("B", "A", 1, tx));
            }
            assertThat(Concurrently.runAll(tasks)).isEmpty();
        });
        assertThat(service.getBalance("A")).isEqualTo(1_000_000);   // 500 each way cancels out
        assertThat(service.getBalance("B")).isEqualTo(1_000_000);
        assertHealthy();
    }

    @Test
    void retryStormOfTransfersNeverDuplicatesAnything() throws Exception {
        account("A", 1_000);
        account("B", 0);
        List<Runnable> tasks = new ArrayList<>();
        for (int i = 0; i < 100; i++) {
            String tx = "TX-" + i;
            for (int retry = 0; retry < 5; retry++) {
                tasks.add(() -> service.transfer("A", "B", 1, tx));   // every request is sent 5 times
            }
        }
        Collections.shuffle(tasks, new Random(11));

        assertThat(Concurrently.runAll(tasks)).isEmpty();
        assertThat(service.getBalance("A")).isEqualTo(900);
        assertThat(service.getBalance("B")).isEqualTo(100);
        assertThat(service.history("A")).hasSize(100);
        assertHealthy();
    }

    /** Deterministic proof of the "independent accounts must not block each other" requirement. */
    @Test
    void operationsOnIndependentAccountsDoNotBlockEachOther() throws Exception {
        account("A", 1_000);
        account("B", 1_000);
        Account a = registry.require("A");

        CompletableFuture<Void> onA;
        a.lock.lock();                                  // simulate a slow operation holding A
        try {
            CompletableFuture.runAsync(() -> service.credit("B", 1, "TX-B")).get(2, TimeUnit.SECONDS);
            onA = CompletableFuture.runAsync(() -> service.credit("A", 1, "TX-A"));
            Thread.sleep(200);
            assertThat(onA.isDone()).as("A is locked, so an operation on A must wait").isFalse();
        } finally {
            a.lock.unlock();
        }
        onA.get(2, TimeUnit.SECONDS);                   // ...and proceeds as soon as the lock is released

        assertThat(service.getBalance("A")).isEqualTo(1_001);
        assertThat(service.getBalance("B")).isEqualTo(1_001);
    }
}