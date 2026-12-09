-- Schema for the customer table. Applied on startup (spring.sql.init.mode=always),
-- idempotently, so it doubles as the migration for a fresh database.
CREATE TABLE IF NOT EXISTS customer (
    id    BIGINT       NOT NULL AUTO_INCREMENT,
    name  VARCHAR(255) NOT NULL,
    email VARCHAR(320) NOT NULL,
    PRIMARY KEY (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;
