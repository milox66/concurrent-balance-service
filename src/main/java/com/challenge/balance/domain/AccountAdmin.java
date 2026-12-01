package com.challenge.balance.domain;

import java.util.List;

/** Administrative / diagnostic operations that are not part of the core money-moving contract. */
public interface AccountAdmin {

    void createAccount(String accountId, long initialBalance);

    /** Immutable, ordered journal of every applied operation on the account. */
    List<LedgerEntry> history(String accountId);

    /** Stop-the-world consistency check of all invariants (diagnostic; takes every account lock). */
    AuditReport audit();
}