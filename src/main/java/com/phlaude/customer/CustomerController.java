package com.phlaude.customer;

import com.phlaude.api.CustomersApi;
import com.phlaude.api.model.Customer;
import com.phlaude.api.model.CustomerInput;
import com.phlaude.tenancy.TenantAccess;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpSession;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.web.bind.annotation.RestController;

/**
 * Implements the spec-generated {@link CustomersApi}. Routing, validation and
 * request/response mapping come from the generated interface, whose method
 * signatures are fixed by the API contract — so the active tenant is resolved
 * from the current request once per call and passed down. The public API shape is
 * unchanged: the tenant is implicit in the session, not a path or body field.
 *
 * <p>The {@code HttpServletRequest} is injected as a proxy; the generated methods
 * carry no request parameter to read the principal and session from.
 */
@RestController
public class CustomerController implements CustomersApi {

    private final CustomerService service;
    private final TenantAccess tenantAccess;
    private final HttpServletRequest request;

    public CustomerController(CustomerService service, TenantAccess tenantAccess,
            HttpServletRequest request) {
        this.service = service;
        this.tenantAccess = tenantAccess;
        this.request = request;
    }

    @Override
    public ResponseEntity<List<Customer>> listCustomers() {
        return ResponseEntity.ok(service.list(activeTenant()));
    }

    @Override
    public ResponseEntity<Customer> getCustomer(Long id) {
        return service.get(activeTenant(), id)
                .map(ResponseEntity::ok).orElseGet(() -> ResponseEntity.notFound().build());
    }

    @Override
    public ResponseEntity<Customer> createCustomer(CustomerInput customerInput) {
        return ResponseEntity.status(HttpStatus.CREATED)
                .body(service.create(activeTenant(), customerInput));
    }

    @Override
    public ResponseEntity<Customer> updateCustomer(Long id, CustomerInput customerInput) {
        return service.update(activeTenant(), id, customerInput)
                .map(ResponseEntity::ok).orElseGet(() -> ResponseEntity.notFound().build());
    }

    @Override
    public ResponseEntity<Void> deleteCustomer(Long id) {
        return service.delete(activeTenant(), id)
                ? ResponseEntity.noContent().build()
                : ResponseEntity.notFound().build();
    }

    /** The active tenant for this request; re-validates membership every call. */
    private long activeTenant() {
        Authentication auth = (Authentication) request.getUserPrincipal();
        OidcUser user = (OidcUser) auth.getPrincipal();
        HttpSession session = request.getSession();
        return tenantAccess.requireActive(user, session);
    }
}
