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