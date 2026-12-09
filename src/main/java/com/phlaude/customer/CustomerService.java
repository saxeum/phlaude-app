package com.phlaude.customer;

import com.phlaude.api.model.Customer;
import com.phlaude.api.model.CustomerInput;
import java.util.List;
import java.util.Optional;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import org.springframework.stereotype.Service;

/** In-memory store standing in for a real repository. */
@Service
public class CustomerService {

    private final AtomicLong sequence = new AtomicLong();
    private final ConcurrentHashMap<Long, Customer> store = new ConcurrentHashMap<>();

    public List<Customer> list() {
        return List.copyOf(store.values());
    }

    public Optional<Customer> get(long id) {
        return Optional.ofNullable(store.get(id));
    }

    public Customer create(CustomerInput input) {
        long id = sequence.incrementAndGet();
        Customer customer = new Customer(id, input.getName(), input.getEmail());
        store.put(id, customer);
        return customer;
    }

    public Optional<Customer> update(long id, CustomerInput input) {
        if (!store.containsKey(id)) {
            return Optional.empty();
        }
        Customer customer = new Customer(id, input.getName(), input.getEmail());
        store.put(id, customer);
        return Optional.of(customer);
    }

    public boolean delete(long id) {
        return store.remove(id) != null;
    }
}
