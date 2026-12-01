package com.challenge.balance.service;

import com.challenge.balance.domain.BalanceException;
import java.util.Collection;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentMap;
import org.springframework.stereotype.Component;

/** Lock-free lookup of accounts. Accounts are never removed, so a successful lookup stays valid forever. */
@Component
public class AccountRegistry {

    private final ConcurrentMap<String, Account> accounts = new ConcurrentHashMap<>();

    void create(String id, long openingBalance) {
        if (accounts.putIfAbsent(id, new Account(id, openingBalance)) != null) {
            throw new BalanceException.DuplicateAccount(id);
        }
    }

    Account require(String id) {
        Account account = accounts.get(id);
        if (account == null) {
            throw new BalanceException.UnknownAccount(id);
        }
        return account;
    }

    Collection<Account> all() {
        return accounts.values();
    }
}