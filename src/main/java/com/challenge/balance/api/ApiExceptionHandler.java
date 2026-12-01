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