package com.phlaude.customer;

import com.phlaude.api.CustomersApi;
import com.phlaude.api.model.Customer;
import com.phlaude.api.model.CustomerInput;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.RestController;

/**
 * Implements the spec-generated {@link CustomersApi}. All routing, validation
 * and request/response mapping comes from the generated interface; this class
 * only supplies the behaviour.
 */
@RestController
public class CustomerController implements CustomersApi {

    private final CustomerService service;

    public CustomerController(CustomerService service) {
        this.service = service;
    }

    @Override
    public ResponseEntity<List<Customer>> listCustomers() {
        return ResponseEntity.ok(service.list());
    }

    @Override
    public ResponseEntity<Customer> getCustomer(Long id) {
        return service.get(id).map(ResponseEntity::ok).orElseGet(() -> ResponseEntity.notFound().build());
    }

    @Override
    public ResponseEntity<Customer> createCustomer(CustomerInput customerInput) {
        return ResponseEntity.status(HttpStatus.CREATED).body(service.create(customerInput));
    }

    @Override
    public ResponseEntity<Customer> updateCustomer(Long id, CustomerInput customerInput) {
        return service.update(id, customerInput).map(ResponseEntity::ok).orElseGet(() -> ResponseEntity.notFound().build());
    }

    @Override
    public ResponseEntity<Void> deleteCustomer(Long id) {
        return service.delete(id)
                ? ResponseEntity.noContent().build()
                : ResponseEntity.notFound().build();
    }
}
