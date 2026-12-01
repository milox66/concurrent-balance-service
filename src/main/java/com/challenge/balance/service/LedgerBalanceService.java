package com.challenge.balance.service;

import com.challenge.balance.domain.AccountAdmin;
import com.challenge.balance.domain.AuditReport;
import com.challenge.balance.domain.BalanceException;
import com.challenge.balance.domain.BalanceService;
import com.challenge.balance.domain.LedgerEntry;
import com.challenge.balance.domain.TransactionType;
import java.math.BigInteger;
import java.time.Clock;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;
import org.springframework.stereotype.Service;

/**
 * In-memory, ledger-backed implementation.
 *
 * Pipeline of every mutating call:  validate -> resolve accounts -> idempotency gate -> lock(s) -> check -> apply.
 * Locks are per account; transfers take both locks in a global (lexicographic) order, which makes deadlock impossible.
 * A transfer first CHECKS both sides and only then APPLIES both, so there is no partial state to roll back.
 */
@Service
public class LedgerBalanceService implements BalanceService, AccountAdmin {

    private static final Pattern ID_PATTERN = Pattern.compile("[A-Za-z0-9._:\\-]{1,128}");

    private final AccountRegistry registry;
    private final IdempotencyGate gate;
    private final Clock clock;

    public LedgerBalanceService(AccountRegistry registry, IdempotencyGate gate, Clock clock) {
        this.registry = registry;
        this.gate = gate;
        this.clock = clock;
    }

    // ------------------------------------------------------------------ admin

    @Override
    public void createAccount(String accountId, long initialBalance) {
        requireId(accountId, "accountId");
        if (initialBalance < 0) {
            throw new BalanceException.InvalidAmount("initialBalance must be >= 0 but was " + initialBalance);
        }
        registry.create(accountId, initialBalance);
    }

    @Override
    public List<LedgerEntry> history(String accountId) {
        requireId(accountId, "accountId");
        Account account = registry.require(accountId);
        account.lock.lock();
        try {
            return account.journalSnapshot();
        } finally {
            account.lock.unlock();
        }
    }

    @Override
    public AuditReport audit() {
        List<Account> accounts = registry.all().stream()
                .sorted(Comparator.comparing((Account a) -> a.id))
                .toList();
        accounts.forEach(a -> a.lock.lock());          // sorted order => same deadlock-free discipline
        try {
            List<String> violations = new ArrayList<>();
            Map<String, Long> transferNet = new HashMap<>();
            BigInteger total = BigInteger.ZERO;

            for (Account a : accounts) {
                long running = a.openingBalance();
                for (LedgerEntry e : a.journalSnapshot()) {
                    running += e.delta();
                    if (e.balanceAfter() != running) {
                        violations.add("Account %s entry #%d: balanceAfter=%d but replay gives %d"
                                .formatted(a.id, e.sequence(), e.balanceAfter(), running));
                    }
                    if (e.type() == TransactionType.TRANSFER_OUT || e.type() == TransactionType.TRANSFER_IN) {
                        transferNet.merge(e.transactionId(), e.delta(), Long::sum);
                    }
                }
                long actual = a.balance();
                if (actual != running) {
                    violations.add("Account %s: balance=%d but opening+journal=%d".formatted(a.id, actual, running));
                }
                if (actual < 0) {
                    violations.add("Account %s has a negative balance: %d".formatted(a.id, actual));
                }
                total = total.add(BigInteger.valueOf(actual));
            }
            transferNet.forEach((tx, net) -> {
                if (net != 0) {
                    violations.add("Transfer %s is not zero-sum (net=%d)".formatted(tx, net));
                }
            });
            return new AuditReport(violations.isEmpty(), accounts.size(), total, List.copyOf(violations));
        } finally {
            for (int i = accounts.size() - 1; i >= 0; i--) {
                accounts.get(i).lock.unlock();
            }
        }
    }

    // ------------------------------------------------------------------ money operations

    @Override
    public void credit(String accountId, long amount, String transactionId) {
        requireId(transactionId, "transactionId");
        requireId(accountId, "accountId");
        requirePositive(amount);
        Account account = registry.require(accountId);
        gate.execute(transactionId, "CREDIT|" + accountId + "|" + amount,
                () -> applySingle(account, transactionId, TransactionType.CREDIT, amount));
    }

    @Override
    public void debit(String accountId, long amount, String transactionId) {
        requireId(transactionId, "transactionId");
        requireId(accountId, "accountId");
        requirePositive(amount);
        Account account = registry.require(accountId);
        gate.execute(transactionId, "DEBIT|" + accountId + "|" + amount,
                () -> applySingle(account, transactionId, TransactionType.DEBIT, -amount));
    }

    @Override
    public void transfer(String sourceAccountId, String destinationAccountId, long amount, String transactionId) {
        requireId(transactionId, "transactionId");
        requireId(sourceAccountId, "sourceAccountId");
        requireId(destinationAccountId, "destinationAccountId");
        if (sourceAccountId.equals(destinationAccountId)) {
            throw new BalanceException.SameAccountTransfer(sourceAccountId);
        }
        requirePositive(amount);
        Account from = registry.require(sourceAccountId);
        Account to = registry.require(destinationAccountId);
        gate.execute(transactionId, "TRANSFER|" + sourceAccountId + "|" + destinationAccountId + "|" + amount,
                () -> moveFunds(from, to, amount, transactionId));
    }

    /** Locked read: never observes a half-finished transfer, because transfers hold both locks until done. */
    @Override
    public long getBalance(String accountId) {
        requireId(accountId, "accountId");
        Account account = registry.require(accountId);
        account.lock.lock();
        try {
            return account.balance();
        } finally {
            account.lock.unlock();
        }
    }

    // ------------------------------------------------------------------ internals

    private void applySingle(Account account, String transactionId, TransactionType type, long delta) {
        account.lock.lock();
        try {
            account.apply(transactionId, type, delta, clock.instant());
        } finally {
            account.lock.unlock();
        }
    }

    private void moveFunds(Account from, Account to, long amount, String transactionId) {
        Account first = from.id.compareTo(to.id) < 0 ? from : to;     // global lock order = lexicographic id
        Account second = (first == from) ? to : from;

        first.lock.lock();
        try {
            second.lock.lock();
            try {
                from.checkApplicable(-amount);      // phase A: check BOTH sides, mutate nothing
                to.checkApplicable(amount);
                Instant now = clock.instant();      // phase B: apply BOTH sides, cannot fail any more
                from.apply(transactionId, TransactionType.TRANSFER_OUT, -amount, now);
                to.apply(transactionId, TransactionType.TRANSFER_IN, amount, now);
            } finally {
                second.lock.unlock();
            }
        } finally {
            first.lock.unlock();
        }
    }

    private static void requireId(String value, String field) {
        if (value == null || !ID_PATTERN.matcher(value).matches()) {
            throw new BalanceException.InvalidIdentifier(field + " must match [A-Za-z0-9._:-]{1,128}");
        }
    }

    private static void requirePositive(long amount) {
        if (amount <= 0) {
            throw new BalanceException.InvalidAmount("amount must be > 0 but was " + amount);
        }
    }
}