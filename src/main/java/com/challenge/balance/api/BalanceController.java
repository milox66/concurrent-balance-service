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