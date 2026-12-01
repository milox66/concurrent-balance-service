package com.challenge.balance.domain;

import java.time.Instant;

/** One immutable line of the per-account journal. delta is signed; balanceAfter is the resulting balance. */
public record LedgerEntry(
        long sequence,
        String transactionId,
        String accountId,
        TransactionType type,
        long delta,
        long balanceAfter,
        Instant at) {
}