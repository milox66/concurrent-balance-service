$ErrorActionPreference = 'Stop'

$root = 'B:\pro1'
if (-not (Test-Path 'B:\')) { throw 'Drive B:\ not found.' }
New-Item -ItemType Directory -Force -Path $root | Out-Null

$utf8 = New-Object System.Text.UTF8Encoding($false)   # UTF-8 WITHOUT BOM (javac rejects a BOM)
function W([string]$rel, [string]$content) {
    $p = Join-Path $root $rel
    New-Item -ItemType Directory -Force -Path (Split-Path $p) | Out-Null
    [System.IO.File]::WriteAllText($p, $content, $utf8)
}

$script:HasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)
if ($script:HasGit -and -not (Test-Path (Join-Path $root '.git'))) {
    Push-Location $root; git init -q; Pop-Location
}
function Commit([string]$msg) {
    Write-Host ">> $msg" -ForegroundColor Cyan
    if (-not $script:HasGit) { return }
    Push-Location $root
    git add -A | Out-Null
    $n = git config user.name
    if ([string]::IsNullOrWhiteSpace($n)) {
        git -c user.name='dev' -c user.email='dev@example.com' commit -q -m $msg | Out-Null
    } else {
        git commit -q -m $msg | Out-Null
    }
    Pop-Location
}

# =====================================================================
# PHASE 1 - project skeleton + domain model
# =====================================================================
W '.gitignore' @'
target/
.idea/
*.iml
.vscode/
*.log
.mvn/wrapper/maven-wrapper.jar
'@

W 'pom.xml' @'
<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0"
         xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
         xsi:schemaLocation="http://maven.apache.org/POM/4.0.0 https://maven.apache.org/xsd/maven-4.0.0.xsd">
    <modelVersion>4.0.0</modelVersion>

    <parent>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-parent</artifactId>
        <version>3.3.5</version>
        <relativePath/>
    </parent>

    <groupId>com.challenge</groupId>
    <artifactId>concurrent-balance-service</artifactId>
    <version>1.0.0</version>
    <name>concurrent-balance-service</name>
    <description>Correct, idempotent, deadlock-free balance service</description>

    <properties>
        <java.version>21</java.version>
        <project.build.sourceEncoding>UTF-8</project.build.sourceEncoding>
    </properties>

    <dependencies>
        <dependency>
            <groupId>org.springframework.boot</groupId>
            <artifactId>spring-boot-starter-web</artifactId>
        </dependency>
        <dependency>
            <groupId>org.springframework.boot</groupId>
            <artifactId>spring-boot-starter-test</artifactId>
            <scope>test</scope>
        </dependency>
    </dependencies>

    <build>
        <plugins>
            <plugin>
                <groupId>org.springframework.boot</groupId>
                <artifactId>spring-boot-maven-plugin</artifactId>
            </plugin>
        </plugins>
    </build>
</project>
'@

W 'src\main\resources\application.yml' @'
spring:
  application:
    name: concurrent-balance-service
  threads:
    virtual:
      enabled: true   # Tomcat request threads become virtual threads (Java 21)
server:
  port: 8080
'@

W 'src\main\java\com\challenge\balance\BalanceApplication.java' @'
package com.challenge.balance;

import java.time.Clock;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.context.annotation.Bean;

@SpringBootApplication
public class BalanceApplication {

    public static void main(String[] args) {
        SpringApplication.run(BalanceApplication.class, args);
    }

    /** Injected so that tests can control time. */
    @Bean
    Clock clock() {
        return Clock.systemUTC();
    }
}
'@

W 'src\main\java\com\challenge\balance\domain\BalanceService.java' @'
package com.challenge.balance.domain;

/**
 * Public contract of the balance service. Every mutating operation is idempotent per transactionId.
 */
public interface BalanceService {

    void credit(String accountId, long amount, String transactionId);

    void debit(String accountId, long amount, String transactionId);

    void transfer(String sourceAccountId, String destinationAccountId, long amount, String transactionId);

    long getBalance(String accountId);
}
'@

W 'src\main\java\com\challenge\balance\domain\AccountAdmin.java' @'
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
'@

W 'src\main\java\com\challenge\balance\domain\TransactionType.java' @'
package com.challenge.balance.domain;

public enum TransactionType {
    CREDIT, DEBIT, TRANSFER_OUT, TRANSFER_IN
}
'@

W 'src\main\java\com\challenge\balance\domain\LedgerEntry.java' @'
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
'@

W 'src\main\java\com\challenge\balance\domain\AuditReport.java' @'
package com.challenge.balance.domain;

import java.math.BigInteger;
import java.util.List;

public record AuditReport(
        boolean consistent,
        int accounts,
        BigInteger totalBalance,
        List<String> violations) {
}
'@

W 'src\main\java\com\challenge\balance\domain\BalanceException.java' @'
package com.challenge.balance.domain;

/**
 * Base type of every expected (business) failure. Stack traces are disabled on purpose: these are
 * normal outcomes, they are cheap to create, and a recorded outcome can be safely re-thrown on replay.
 */
public abstract class BalanceException extends RuntimeException {

    private final String code;

    protected BalanceException(String code, String message) {
        super(message, null, false, false);
        this.code = code;
    }

    public String code() {
        return code;
    }

    public static final class InvalidAmount extends BalanceException {
        public InvalidAmount(String message) {
            super("INVALID_AMOUNT", message);
        }
    }

    public static final class InvalidIdentifier extends BalanceException {
        public InvalidIdentifier(String message) {
            super("INVALID_IDENTIFIER", message);
        }
    }

    public static final class SameAccountTransfer extends BalanceException {
        public SameAccountTransfer(String accountId) {
            super("SAME_ACCOUNT_TRANSFER", "Source and destination are the same account: '" + accountId + "'");
        }
    }

    public static final class UnknownAccount extends BalanceException {
        public UnknownAccount(String accountId) {
            super("UNKNOWN_ACCOUNT", "Unknown account '" + accountId + "'");
        }
    }

    public static final class DuplicateAccount extends BalanceException {
        public DuplicateAccount(String accountId) {
            super("DUPLICATE_ACCOUNT", "Account '" + accountId + "' already exists");
        }
    }

    public static final class InsufficientFunds extends BalanceException {
        public InsufficientFunds(String accountId, long balance, long requested) {
            super("INSUFFICIENT_FUNDS", "Insufficient funds on account '%s': balance=%d, requested=%d"
                    .formatted(accountId, balance, requested));
        }
    }

    public static final class BalanceOverflow extends BalanceException {
        public BalanceOverflow(String accountId) {
            super("BALANCE_OVERFLOW", "Operation would overflow the balance of account '" + accountId + "'");
        }
    }

    public static final class IdempotencyConflict extends BalanceException {
        public IdempotencyConflict(String transactionId) {
            super("IDEMPOTENCY_CONFLICT",
                    "transactionId '" + transactionId + "' was already used with a different request payload");
        }
    }
}
'@

Commit 'phase 1: project skeleton and domain model (contract, ledger entry, typed business errors)'

# =====================================================================
# PHASE 2 - engine: per-account locks, ordered locking, idempotency gate, ledger, audit
# =====================================================================
W 'src\main\java\com\challenge\balance\service\Account.java' @'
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
'@

W 'src\main\java\com\challenge\balance\service\AccountRegistry.java' @'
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
'@

W 'src\main\java\com\challenge\balance\service\IdempotencyGate.java' @'
package com.challenge.balance.service;

import com.challenge.balance.domain.BalanceException;
import java.util.concurrent.CancellationException;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionException;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentMap;
import org.springframework.stereotype.Component;

/**
 * "Claim, execute, publish" idempotency.
 *
 * The first thread to claim a transactionId (atomic putIfAbsent) becomes the OWNER and runs the operation.
 * Every concurrent or later duplicate becomes a FOLLOWER: it waits for the owner's outcome and replays it
 * (success -> return, business rejection -> re-throw the same rejection) without touching any balance.
 *
 * - Same id + different payload (fingerprint)      -> IdempotencyConflict (client bug, never silently ignored).
 * - Business rejection (e.g. insufficient funds)   -> recorded as the final outcome of that id.
 * - Unexpected crash of the owner                  -> claim is released so a retry can run again.
 */
@Component
public class IdempotencyGate {

    private record Outcome(BalanceException rejection) { }

    private static final class Claim {
        final String fingerprint;
        final CompletableFuture<Outcome> outcome = new CompletableFuture<>();

        Claim(String fingerprint) {
            this.fingerprint = fingerprint;
        }
    }

    private final ConcurrentMap<String, Claim> claims = new ConcurrentHashMap<>();

    public void execute(String transactionId, String fingerprint, Runnable operation) {
        while (true) {
            Claim mine = new Claim(fingerprint);
            Claim prior = claims.putIfAbsent(transactionId, mine);

            if (prior == null) {
                runAsOwner(transactionId, mine, operation);
                return;
            }
            if (!prior.fingerprint.equals(fingerprint)) {
                throw new BalanceException.IdempotencyConflict(transactionId);
            }
            Outcome outcome;
            try {
                outcome = prior.outcome.join();
            } catch (CompletionException | CancellationException ownerCrashed) {
                continue;   // owner failed unexpectedly and released the claim: try to become the owner
            }
            if (outcome.rejection() != null) {
                throw outcome.rejection();
            }
            return;
        }
    }

    private void runAsOwner(String transactionId, Claim claim, Runnable operation) {
        try {
            operation.run();
        } catch (BalanceException rejection) {
            claim.outcome.complete(new Outcome(rejection));
            throw rejection;
        } catch (RuntimeException | Error unexpected) {
            claims.remove(transactionId, claim);
            claim.outcome.completeExceptionally(unexpected);
            throw unexpected;
        }
        claim.outcome.complete(new Outcome(null));
    }

    public int trackedTransactions() {
        return claims.size();
    }
}
'@

W 'src\main\java\com\challenge\balance\service\LedgerBalanceService.java' @'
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
'@

Commit 'phase 2: concurrency engine (per-account locks, ordered locking, claim-based idempotency gate, ledger, audit)'

# =====================================================================
# PHASE 3 - tests: functional, idempotency, concurrency/race stress, deadlock, independence
# =====================================================================
W 'src\test\java\com\challenge\balance\support\Concurrently.java' @'
package com.challenge.balance.support;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Race-maximizing test harness: every task is parked behind a single start gate and released at once. */
public final class Concurrently {

    private Concurrently() { }

    /** Runs all tasks on virtual threads released simultaneously; returns every exception that was thrown. */
    public static List<Throwable> runAll(List<Runnable> tasks) throws InterruptedException {
        CountDownLatch ready = new CountDownLatch(tasks.size());
        CountDownLatch go = new CountDownLatch(1);
        List<Throwable> failures = Collections.synchronizedList(new ArrayList<>());
        try (ExecutorService pool = Executors.newVirtualThreadPerTaskExecutor()) {
            for (Runnable task : tasks) {
                pool.submit(() -> {
                    ready.countDown();
                    try {
                        go.await();
                        task.run();
                    } catch (Throwable t) {
                        failures.add(t);
                    }
                });
            }
            ready.await();
            go.countDown();
        }   // close() waits for every task to finish
        return failures;
    }
}
'@

W 'src\test\java\com\challenge\balance\service\ServiceTestBase.java' @'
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
'@

W 'src\test\java\com\challenge\balance\service\BalanceServiceTest.java' @'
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
'@

W 'src\test\java\com\challenge\balance\service\IdempotencyTest.java' @'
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
'@

W 'src\test\java\com\challenge\balance\service\ConcurrencyTest.java' @'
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
'@

Commit 'phase 3: test suite (functional, idempotency, race-maximizing concurrency, deadlock and independence proofs)'

# =====================================================================
# PHASE 4 - optional REST API
# =====================================================================
W 'src\main\java\com\challenge\balance\api\BalanceController.java' @'
package com.challenge.balance.api;

import com.challenge.balance.domain.AccountAdmin;
import com.challenge.balance.domain.AuditReport;
import com.challenge.balance.domain.BalanceService;
import com.challenge.balance.domain.LedgerEntry;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api")
public class BalanceController {

    public record CreateAccountRequest(String accountId, long initialBalance) { }

    public record MoneyRequest(String accountId, long amount, String transactionId) { }

    public record TransferRequest(String sourceAccountId, String destinationAccountId, long amount,
                                  String transactionId) { }

    public record BalanceResponse(String accountId, long balance) { }

    public record TransactionResponse(String transactionId, String status) { }

    private final BalanceService balances;
    private final AccountAdmin admin;

    public BalanceController(BalanceService balances, AccountAdmin admin) {
        this.balances = balances;
        this.admin = admin;
    }

    @PostMapping("/accounts")
    public ResponseEntity<BalanceResponse> createAccount(@RequestBody CreateAccountRequest request) {
        admin.createAccount(request.accountId(), request.initialBalance());
        return ResponseEntity.status(HttpStatus.CREATED)
                .body(new BalanceResponse(request.accountId(), request.initialBalance()));
    }

    @GetMapping("/accounts/{accountId}/balance")
    public BalanceResponse balance(@PathVariable String accountId) {
        return new BalanceResponse(accountId, balances.getBalance(accountId));
    }

    @GetMapping("/accounts/{accountId}/history")
    public List<LedgerEntry> history(@PathVariable String accountId) {
        return admin.history(accountId);
    }

    @PostMapping("/transactions/credit")
    public TransactionResponse credit(@RequestBody MoneyRequest request) {
        balances.credit(request.accountId(), request.amount(), request.transactionId());
        return new TransactionResponse(request.transactionId(), "OK");
    }

    @PostMapping("/transactions/debit")
    public TransactionResponse debit(@RequestBody MoneyRequest request) {
        balances.debit(request.accountId(), request.amount(), request.transactionId());
        return new TransactionResponse(request.transactionId(), "OK");
    }

    @PostMapping("/transactions/transfer")
    public TransactionResponse transfer(@RequestBody TransferRequest request) {
        balances.transfer(request.sourceAccountId(), request.destinationAccountId(), request.amount(),
                request.transactionId());
        return new TransactionResponse(request.transactionId(), "OK");
    }

    @GetMapping("/audit")
    public AuditReport audit() {
        return admin.audit();
    }
}
'@

W 'src\main\java\com\challenge\balance\api\ApiExceptionHandler.java' @'
package com.challenge.balance.api;

import com.challenge.balance.domain.BalanceException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

/** Maps typed business errors to RFC 7807 problem responses. */
@RestControllerAdvice
public class ApiExceptionHandler {

    @ExceptionHandler(BalanceException.class)
    public ResponseEntity<ProblemDetail> handle(BalanceException e) {
        HttpStatus status = switch (e.code()) {
            case "UNKNOWN_ACCOUNT" -> HttpStatus.NOT_FOUND;
            case "DUPLICATE_ACCOUNT", "IDEMPOTENCY_CONFLICT" -> HttpStatus.CONFLICT;
            case "INSUFFICIENT_FUNDS", "BALANCE_OVERFLOW" -> HttpStatus.UNPROCESSABLE_ENTITY;
            default -> HttpStatus.BAD_REQUEST;
        };
        ProblemDetail problem = ProblemDetail.forStatusAndDetail(status, e.getMessage());
        problem.setTitle(e.code());
        problem.setProperty("code", e.code());
        return ResponseEntity.status(status).body(problem);
    }
}
'@

W 'src\test\java\com\challenge\balance\api\BalanceApiTest.java' @'
package com.challenge.balance.api;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.request.MockMvcRequestBuilders;

@SpringBootTest
@AutoConfigureMockMvc
class BalanceApiTest {

    @Autowired
    MockMvc mvc;

    private ResultActions post(String path, String json) throws Exception {
        return mvc.perform(MockMvcRequestBuilders.post(path).contentType(MediaType.APPLICATION_JSON).content(json));
    }

    @Test
    void creditIsIdempotentOverHttp() throws Exception {
        post("/api/accounts", "{\"accountId\":\"http-a\",\"initialBalance\":1000}").andExpect(status().isCreated());
        String credit = "{\"accountId\":\"http-a\",\"amount\":500,\"transactionId\":\"HTTP-TX-1\"}";
        for (int i = 0; i < 3; i++) {
            post("/api/transactions/credit", credit).andExpect(status().isOk());
        }
        mvc.perform(get("/api/accounts/http-a/balance"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.balance").value(1500));
    }

    @Test
    void transferWorksAndAuditStaysConsistent() throws Exception {
        post("/api/accounts", "{\"accountId\":\"http-t1\",\"initialBalance\":1000}").andExpect(status().isCreated());
        post("/api/accounts", "{\"accountId\":\"http-t2\",\"initialBalance\":500}").andExpect(status().isCreated());
        post("/api/transactions/transfer",
                "{\"sourceAccountId\":\"http-t1\",\"destinationAccountId\":\"http-t2\",\"amount\":300,\"transactionId\":\"HTTP-TX-T\"}")
                .andExpect(status().isOk());
        mvc.perform(get("/api/accounts/http-t1/balance")).andExpect(jsonPath("$.balance").value(700));
        mvc.perform(get("/api/accounts/http-t2/balance")).andExpect(jsonPath("$.balance").value(800));
        mvc.perform(get("/api/audit")).andExpect(jsonPath("$.consistent").value(true));
    }

    @Test
    void businessErrorsAreMappedToProperStatusCodes() throws Exception {
        post("/api/accounts", "{\"accountId\":\"http-e\",\"initialBalance\":100}").andExpect(status().isCreated());
        post("/api/accounts", "{\"accountId\":\"http-e\",\"initialBalance\":100}").andExpect(status().isConflict());

        post("/api/transactions/debit", "{\"accountId\":\"http-e\",\"amount\":500,\"transactionId\":\"HTTP-E-1\"}")
                .andExpect(status().isUnprocessableEntity())
                .andExpect(jsonPath("$.code").value("INSUFFICIENT_FUNDS"));
        post("/api/transactions/credit", "{\"accountId\":\"http-e\",\"amount\":0,\"transactionId\":\"HTTP-E-2\"}")
                .andExpect(status().isBadRequest());
        post("/api/transactions/credit", "{\"accountId\":\"http-missing\",\"amount\":5,\"transactionId\":\"HTTP-E-3\"}")
                .andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value("UNKNOWN_ACCOUNT"));
    }
}
'@

Commit 'phase 4: optional REST API with RFC 7807 error mapping'

# =====================================================================
# PHASE 5 - README (design, decisions, trade-offs, roadmap)
# =====================================================================
W 'README.md' @'
# Concurrent Balance Service

A small, **correct-first** balance service (credit / debit / transfer) for Java 21 + Spring Boot.
It stays correct under heavy concurrency and client retries, and it explains its own trade-offs.

```
./mvnw test          # (Windows: mvnw.cmd test)   - needs only JDK 21, no database, no Docker
./mvnw spring-boot:run   # optional REST API on :8080
```

> If `mvnw` is missing, generate it once with `mvn -N wrapper:wrapper` (or just use an installed Maven: `mvn test`).

## 1. Architecture

```
 BalanceController (optional REST, RFC 7807 errors)
          |
 LedgerBalanceService   validate -> resolve accounts -> IdempotencyGate -> lock(s) -> check -> apply
      |            |                         |
 AccountRegistry   Account (lock + balance + journal)      IdempotencyGate (claim / execute / publish)
 (ConcurrentHashMap)
```

| Component | Responsibility |
|---|---|
| `BalanceService` | The required interface (`credit`, `debit`, `transfer`, `getBalance`). |
| `AccountAdmin` | `createAccount`, `history`, `audit` (not part of the money-moving contract). |
| `Account` | One `ReentrantLock` + `balance` + append-only **journal** of `LedgerEntry`. State is only reachable while holding the lock (asserted at runtime). |
| `AccountRegistry` | Lock-free lookup of accounts; unknown id -> `UnknownAccount`. |
| `IdempotencyGate` | Exactly-once execution per `transactionId`, including concurrent duplicates. |
| `LedgerBalanceService` | Orchestrates everything and implements the audit. |

**Innovation / extras beyond the brief**

* **Ledger journal + `audit()`**: every applied operation writes an immutable `LedgerEntry` (`delta`, `balanceAfter`).
  `audit()` replays the journal and proves: `balance = opening + sum(deltas)`, no negative balance, every transfer is zero-sum.
  Tests call it after every stress scenario, so "no lost update" is verified structurally, not only by a final number.
* **Fail-fast lock discipline**: `Account` throws if its state is touched without its lock.
* **Request fingerprint**: re-using a `transactionId` with a different payload is rejected (`IdempotencyConflict`) instead of silently ignored.
* **Overflow safety**: `Long.MAX_VALUE` overflow is rejected like any other invariant violation.
* **Virtual threads**: tests run on virtual threads released by one start gate (maximum race pressure); the REST layer also uses virtual threads.

## 2. Concurrency

* **Thread safety = one `ReentrantLock` per account** (fine-grained locking). Operations on different accounts never share a lock, so they run fully in parallel
  (proved deterministically by `operationsOnIndependentAccountsDoNotBlockEachOther`).
* **Why locks, not CAS/`synchronized`/a global lock?** A transfer must change two accounts atomically and a debit needs *check-then-act*.
  Per-account locks give that with simple, obviously-correct code. A global lock would serialize unrelated accounts; CAS on a single balance cannot make a two-account transfer atomic.
  `ReentrantLock` (not `synchronized`) is used because it does not pin virtual threads on Java 21.
* Concurrent operations on **one** account are serialized by its lock: `debit(A,700)` x2 on a balance of 1000 -> exactly one wins, the other gets `InsufficientFunds` (`twoConcurrentDebits...`, repeated 200x).
* `getBalance` takes the same lock, so a reader can never observe a half-finished transfer.

## 3. Idempotency

`IdempotencyGate` implements **claim -> execute -> publish**:

1. `putIfAbsent(transactionId, claim)` is atomic. The winner is the *owner* and runs the operation.
2. Concurrent or later duplicates are *followers*: they wait for the owner's outcome and **replay** it. No second execution, no second lock acquisition.
3. Outcome is stored per id: success, or a **business rejection** (e.g. insufficient funds). A retry of a rejected request returns the *same* rejection even if money arrived in between (consistent semantics, same as payment APIs).
4. Same id + different payload -> `IdempotencyConflict`.
5. If the owner crashes with an *unexpected* error, the claim is released so the client can retry.

Validation errors (bad amount, unknown account, same-account transfer) are rejected **before** the gate and do **not** consume the `transactionId`.

## 4. Transfer atomicity and deadlocks

* A transfer takes **both** account locks, then **checks both sides** (`checkApplicable`: enough funds, no overflow) and only then **applies both**.
  After the check phase nothing can fail, so there is never a partial transfer and nothing to roll back.
* **Deadlock is impossible by construction**: locks are always acquired in lexicographic order of account id, so `A->B` and `B->A` use the same order (verified by `opposingTransfersBetweenTheSameTwoAccountsNeverDeadlock` with a preemptive timeout).
  `audit()` uses the same order.

## 5. Validation decisions

| Case | Behaviour |
|---|---|
| `amount <= 0` | `InvalidAmount` |
| Unknown account | `UnknownAccount` (HTTP 404) |
| **Same-account transfer** | **Rejected** (`SameAccountTransfer`). It is a no-op that is almost always a client bug; failing loudly is safer than silently succeeding. The id is not consumed. |
| Malformed ids | `InvalidIdentifier` (`[A-Za-z0-9._:-]{1,128}`; also keeps idempotency fingerprints unambiguous) |
| Overflow | `BalanceOverflow` |

## 6. Tests (`./mvnw test`)

* `BalanceServiceTest` - functional behaviour, validation, overflow, journal, audit.
* `IdempotencyTest` - credit/debit/transfer x3 retries, replay of rejections, payload conflicts, **300 concurrent duplicates**.
* `ConcurrencyTest` - competing debits (x200), 1,000 mixed operations on one account (exact final balance), never-negative under contention,
  5,000 random transfers across 20 accounts (conservation of money), opposing-transfer deadlock test, retry storm, lock-independence proof.
* `BalanceApiTest` - HTTP smoke test and status-code mapping.

## 7. Trade-offs and known limitations

* **State is in memory** (no persistence): chosen to keep the focus on correctness/concurrency; no Redis/Kafka/DB/Docker is used because none is needed for these requirements.
* The idempotency map and journals **grow without bound**. Production needs a TTL / compaction.
* Single JVM only: in-process locks do not coordinate multiple instances.
* `audit()` is stop-the-world (all locks) - a diagnostic, not a hot-path call.
* Rethrown rejections on replay are the recorded exception instance (no stack trace by design).

## 8. If I had more time

1. Persistence with **PostgreSQL**: `UNIQUE(transaction_id)` for idempotency, `SELECT ... FOR UPDATE` with ordered row locks (or optimistic version column) for transfers, same ordering rule against deadlocks. Trade-off: latency and operational cost.
2. Idempotency TTL + background compaction of journals (snapshots).
3. Multi-instance: shard by `accountId` (consistent hashing) or move claims to Redis (`SET NX`) - trade-off: a new failure mode and eventual-expiry semantics.
4. Property-based tests (jqwik) and JMH benchmarks; metrics (lock wait time, replay count).
'@

Commit 'phase 5: README (architecture, concurrency, idempotency, atomicity, trade-offs, roadmap)'

# =====================================================================
# PHASE 6 - Maven wrapper + run the tests (only if Maven is installed)
# =====================================================================
$mvn = Get-Command mvn -ErrorAction SilentlyContinue
if ($mvn) {
    Push-Location $root
    Write-Host '>> generating Maven wrapper' -ForegroundColor Cyan
    mvn -q -N wrapper:wrapper "-Dmaven=3.9.9"
    Pop-Location
    Commit 'phase 6: add Maven wrapper (./mvnw test)'
    Push-Location $root
    Write-Host '>> running tests' -ForegroundColor Cyan
    .\mvnw.cmd test
    Pop-Location
} else {
    Write-Host ''
    Write-Host 'Maven not found in PATH. Install JDK 21 + Maven, then run:' -ForegroundColor Yellow
    Write-Host '  cd /d B:\pro1' -ForegroundColor Yellow
    Write-Host '  mvn -N wrapper:wrapper && mvnw.cmd test' -ForegroundColor Yellow
}

Write-Host ''
Write-Host 'DONE. Project is in B:\pro1' -ForegroundColor Green
