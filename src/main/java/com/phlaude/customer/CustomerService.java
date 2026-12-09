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
 * Customers backed by a shared MySQL database. Because every task reads and
 * writes the same rows, requests no longer depend on which instance serves
 * them — a create on one ECS task is visible on the other.
 */
@Service
public class CustomerService {

    private static final RowMapper<Customer> MAPPER = (rs, rowNum) ->
            new Customer(rs.getLong("id"), rs.getString("name"), rs.getString("email"));

    private final JdbcTemplate jdbc;

    public CustomerService(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public List<Customer> list() {
        return jdbc.query("SELECT id, name, email FROM customer ORDER BY id", MAPPER);
    }

    public Optional<Customer> get(long id) {
        return jdbc.query("SELECT id, name, email FROM customer WHERE id = ?", MAPPER, id)
                .stream().findFirst();
    }

    @Transactional
    public Customer create(CustomerInput input) {
        KeyHolder keyHolder = new GeneratedKeyHolder();
        jdbc.update(con -> {
            var ps = con.prepareStatement(
                    "INSERT INTO customer (name, email) VALUES (?, ?)",
                    java.sql.Statement.RETURN_GENERATED_KEYS);
            ps.setString(1, input.getName());
            ps.setString(2, input.getEmail());
            return ps;
        }, keyHolder);
        long id = keyHolder.getKey().longValue();
        return new Customer(id, input.getName(), input.getEmail());
    }

    @Transactional
    public Optional<Customer> update(long id, CustomerInput input) {
        int rows = jdbc.update(
                "UPDATE customer SET name = ?, email = ? WHERE id = ?",
                input.getName(), input.getEmail(), id);
        return rows == 0 ? Optional.empty()
                : Optional.of(new Customer(id, input.getName(), input.getEmail()));
    }

    @Transactional
    public boolean delete(long id) {
        return jdbc.update("DELETE FROM customer WHERE id = ?", id) > 0;
    }
}
