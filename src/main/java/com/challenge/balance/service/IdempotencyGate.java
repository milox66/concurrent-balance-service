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