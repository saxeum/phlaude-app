package com.phlaude;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class AppTest {

    @Test
    void greetsTheGivenName() {
        assertEquals("Hello, world!", App.greeting("world"));
    }
}
