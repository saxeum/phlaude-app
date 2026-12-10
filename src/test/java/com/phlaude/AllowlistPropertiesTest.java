package com.phlaude;

import static org.assertj.core.api.Assertions.assertThat;

import com.phlaude.security.AllowlistProperties;
import java.util.List;
import org.junit.jupiter.api.Test;

/**
 * The allowlist decides who may sign in (#51). The check is on the verified Google
 * email; these are the rules it applies. A misconfigured (empty) list must admit
 * nobody, not everybody.
 */
class AllowlistPropertiesTest {

    @Test
    void admitsAListedAddress() {
        var props = new AllowlistProperties(List.of("datafabricz@gmail.com"));
        assertThat(props.allows("datafabricz@gmail.com")).isTrue();
    }

    @Test
    void isCaseInsensitive() {
        var props = new AllowlistProperties(List.of("DataFabricz@Gmail.com"));
        assertThat(props.allows("datafabricz@gmail.com")).isTrue();
    }

    @Test
    void refusesAnUnlistedAddress() {
        var props = new AllowlistProperties(List.of("datafabricz@gmail.com"));
        assertThat(props.allows("someone@else.com")).isFalse();
    }

    @Test
    void emptyListAdmitsNobody() {
        assertThat(new AllowlistProperties(List.of()).allows("datafabricz@gmail.com")).isFalse();
        assertThat(new AllowlistProperties(null).allows("datafabricz@gmail.com")).isFalse();
    }

    @Test
    void refusesANullEmail() {
        var props = new AllowlistProperties(List.of("datafabricz@gmail.com"));
        assertThat(props.allows(null)).isFalse();
    }

    @Test
    void wildcardAdmitsAnyone() {
        var props = new AllowlistProperties(List.of(AllowlistProperties.ANY));
        assertThat(props.allows("datafabricz@gmail.com")).isTrue();
        assertThat(props.allows("someone@else.com")).isTrue();
    }

    @Test
    void wildcardAmongEntriesStillAdmitsAnyone() {
        var props = new AllowlistProperties(List.of("datafabricz@gmail.com", "*"));
        assertThat(props.allows("stranger@example.com")).isTrue();
    }

    @Test
    void wildcardStillRefusesANullEmail() {
        var props = new AllowlistProperties(List.of("*"));
        assertThat(props.allows(null)).isFalse();
    }
}
