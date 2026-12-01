package com.challenge.balance.service;

import java.time.Clock;

/** Fresh, isolated service graph for every test method (JUnit creates a new instance per test). */
abstract class ServiceTestBase {

    protected final AccountRegistry registry = new AccountRegistry();
    protected final IdempotencyGate gate = new IdempotencyGate();
    protected final LedgerBalanceService service = new LedgerBalanceService(registry, gate, Clock.systemUTC());

    protected void account(String id, long openingBalance) {
        service.createAccount(id, openingBalance);
    }
}