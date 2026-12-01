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