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