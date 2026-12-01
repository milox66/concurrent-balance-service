package com.challenge.balance.service;

import com.challenge.balance.domain.BalanceException;
import com.challenge.balance.domain.LedgerEntry;
import com.challenge.balance.domain.TransactionType;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.locks.ReentrantLock;

/**
 * One account = one lock + one balance + one append-only journal.
 * All state is guarded by {@link #lock}; every accessor asserts that the caller holds it,
 * so a forgotten lock fails loudly in tests instead of silently racing in production.
 */
final class Account {

    final String id;
    final ReentrantLock lock = new ReentrantLock();

    private final long openingBalance;
    private long balance;                                            // guarded by lock
    private final List<LedgerEntry> journal = new ArrayList<>();     // guarded by lock

    Account(String id, long openingBalance) {
        this.id = id;
        this.openingBalance = openingBalance;
        this.balance = openingBalance;
    }

    long openingBalance() {
        return openingBalance;
    }

    long balance() {
        assertHeld();
        return balance;
    }

    List<LedgerEntry> journalSnapshot() {
        assertHeld();
        return List.copyOf(journal);
    }

    /** Pure check: throws if applying delta would break an invariant. Mutates nothing. */
    void checkApplicable(long delta) {
        assertHeld();
        if (delta < 0 && balance + delta < 0) {
            throw new BalanceException.InsufficientFunds(id, balance, -delta);
        }
        if (delta > 0 && balance > Long.MAX_VALUE - delta) {
            throw new BalanceException.BalanceOverflow(id);
        }
    }

    void apply(String transactionId, TransactionType type, long delta, Instant at) {
        checkApplicable(delta);
        balance += delta;
        journal.add(new LedgerEntry(journal.size() + 1L, transactionId, id, type, delta, balance, at));
    }

    private void assertHeld() {
        if (!lock.isHeldByCurrentThread()) {
            throw new IllegalStateException("Account " + id + " accessed without holding its lock");
        }
    }
}