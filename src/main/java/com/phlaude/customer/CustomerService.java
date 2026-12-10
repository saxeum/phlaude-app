package com.phlaude.customer;

import com.phlaude.api.model.Customer;
import com.phlaude.api.model.CustomerInput;
import java.util.List;
import java.util.Optional;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.jdbc.support.KeyHolder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * Customers backed by a shared MySQL database. Every statement is scoped to a
 * tenant: there is no method without a {@code tenantId}, so no caller can read or
 * write across the partition. A row in another tenant is simply not found, which
 * the controller turns into a 404 — existence does not leak.
 */
@Service
public class CustomerService {

    private static final RowMapper<Customer> MAPPER = (rs, rowNum) ->
            new Customer(rs.getLong("id"), rs.getString("name"), rs.getString("email"));

    private final JdbcTemplate jdbc;

    public CustomerService(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public List<Customer> list(long tenantId) {
        return jdbc.query(
                "SELECT id, name, email FROM customer WHERE tenant_id = ? ORDER BY id",
                MAPPER, tenantId);
    }

    public Optional<Customer> get(long tenantId, long id) {
        return jdbc.query(
                "SELECT id, name, email FROM customer WHERE tenant_id = ? AND id = ?",
                MAPPER, tenantId, id).stream().findFirst();
    }

    @Transactional
    public Customer create(long tenantId, CustomerInput input) {
        KeyHolder keyHolder = new GeneratedKeyHolder();
        jdbc.update(con -> {
            var ps = con.prepareStatement(
                    "INSERT INTO customer (tenant_id, name, email) VALUES (?, ?, ?)",
                    java.sql.Statement.RETURN_GENERATED_KEYS);
            ps.setLong(1, tenantId);
            ps.setString(2, input.getName());
            ps.setString(3, input.getEmail());
            return ps;
        }, keyHolder);
        long id = keyHolder.getKey().longValue();
        return new Customer(id, input.getName(), input.getEmail());
    }

    @Transactional
    public Optional<Customer> update(long tenantId, long id, CustomerInput input) {
        int rows = jdbc.update(
                "UPDATE customer SET name = ?, email = ? WHERE tenant_id = ? AND id = ?",
                input.getName(), input.getEmail(), tenantId, id);
        return rows == 0 ? Optional.empty()
                : Optional.of(new Customer(id, input.getName(), input.getEmail()));
    }

    @Transactional
    public boolean delete(long tenantId, long id) {
        return jdbc.update(
                "DELETE FROM customer WHERE tenant_id = ? AND id = ?", tenantId, id) > 0;
    }
}
