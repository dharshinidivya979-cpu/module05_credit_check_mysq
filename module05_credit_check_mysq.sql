-- =====================================================================
-- MODULE 05 (MySQL 8 / MySQL Workbench version)
-- Credit-limit validation on ORDERS_LINE.
-- MySQL has no COMPOUND triggers and no statement-level triggers, so the
-- same idea is built with row triggers that call ONE shared procedure.
-- Run all: Ctrl+Shift+Enter. Safe to re-run.
-- =====================================================================
SET SQL_SAFE_UPDATES = 0;

CREATE DATABASE IF NOT EXISTS plsql_capstone;
USE plsql_capstone;

-- ---------- 0. CLEAN UP ----------------------------------------------
DROP TRIGGER   IF EXISTS trg_orders_line_ai;
DROP TRIGGER   IF EXISTS trg_orders_line_au;
DROP PROCEDURE IF EXISTS sp_recalc_order_credit;
DROP PROCEDURE IF EXISTS sp_try_update_qty;
DROP TABLE IF EXISTS orders_line, orders_hdr, customers_tier;

-- ---------- 1. TABLES -------------------------------------------------
CREATE TABLE customers_tier (
  customer_id      INT           NOT NULL PRIMARY KEY,
  credit_limit     DECIMAL(14,2) NOT NULL,
  current_exposure DECIMAL(14,2) NOT NULL DEFAULT 0
) ENGINE=InnoDB;

CREATE TABLE orders_hdr (
  order_id     INT           NOT NULL PRIMARY KEY,
  customer_id  INT           NOT NULL,
  total_amount DECIMAL(14,2) NOT NULL DEFAULT 0,
  CONSTRAINT fk_hdr_cust FOREIGN KEY (customer_id) REFERENCES customers_tier(customer_id)
) ENGINE=InnoDB;

CREATE TABLE orders_line (
  line_id     INT           NOT NULL PRIMARY KEY,
  order_id    INT           NOT NULL,
  qty         INT           NOT NULL,
  unit_price  DECIMAL(12,2) NOT NULL,
  line_status VARCHAR(12)   NOT NULL DEFAULT 'OPEN',
  KEY ix_line_order (order_id),
  CONSTRAINT fk_line_hdr FOREIGN KEY (order_id) REFERENCES orders_hdr(order_id)
) ENGINE=InnoDB;

-- ---------- 2. PROCEDURES AND TRIGGERS -------------------------------
DELIMITER $$

-- Shared validation: recompute the order total, check the credit limit,
-- then update the header and the customer exposure.
CREATE PROCEDURE sp_recalc_order_credit (IN p_order_id INT)
BEGIN
  DECLARE v_new_tot  DECIMAL(14,2);
  DECLARE v_old_tot  DECIMAL(14,2);
  DECLARE v_delta    DECIMAL(14,2);
  DECLARE v_cust_id  INT;
  DECLARE v_limit    DECIMAL(14,2);
  DECLARE v_exposure DECIMAL(14,2);
  DECLARE v_msg      VARCHAR(200);

  SELECT IFNULL(SUM(qty * unit_price), 0) INTO v_new_tot
  FROM   orders_line
  WHERE  order_id = p_order_id AND line_status <> 'CANCELLED';

  SELECT customer_id, total_amount INTO v_cust_id, v_old_tot
  FROM   orders_hdr
  WHERE  order_id = p_order_id
  FOR UPDATE;

  SET v_delta = v_new_tot - v_old_tot;

  SELECT credit_limit, current_exposure INTO v_limit, v_exposure
  FROM   customers_tier
  WHERE  customer_id = v_cust_id
  FOR UPDATE;

  -- only block increases; reductions are always allowed
  IF v_delta > 0 AND (v_exposure + v_delta) > v_limit THEN
    SET v_msg = CONCAT('Credit limit exceeded for Customer ', v_cust_id);
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_msg;   -- rolls back the statement
  END IF;

  UPDATE orders_hdr SET total_amount = v_new_tot WHERE order_id = p_order_id;
  UPDATE customers_tier
     SET current_exposure = current_exposure + v_delta
   WHERE customer_id = v_cust_id;
END$$

CREATE TRIGGER trg_orders_line_ai AFTER INSERT ON orders_line
FOR EACH ROW
BEGIN
  CALL sp_recalc_order_credit(NEW.order_id);
END$$

-- fires only when qty, unit_price or line_status actually changed
CREATE TRIGGER trg_orders_line_au AFTER UPDATE ON orders_line
FOR EACH ROW
BEGIN
  IF NOT (OLD.qty <=> NEW.qty
          AND OLD.unit_price <=> NEW.unit_price
          AND OLD.line_status <=> NEW.line_status) THEN
    CALL sp_recalc_order_credit(NEW.order_id);
  END IF;
END$$

-- test helper: runs an UPDATE and shows the error message instead of stopping the script
CREATE PROCEDURE sp_try_update_qty (IN p_line_id INT, IN p_qty INT)
BEGIN
  DECLARE v_msg TEXT;
  DECLARE EXIT HANDLER FOR SQLSTATE '45000'
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
    SELECT CONCAT('Caught: ', v_msg) AS result;
  END;
  UPDATE orders_line SET qty = p_qty WHERE line_id = p_line_id;
  SELECT 'Update succeeded' AS result;
END$$

DELIMITER ;

-- ---------- 3. TEST DATA ---------------------------------------------
INSERT INTO customers_tier (customer_id, credit_limit, current_exposure) VALUES (1, 10000, 0), (2, 500, 0);
INSERT INTO orders_hdr (order_id, customer_id) VALUES (100, 1), (200, 2);

-- ---------- 4. TESTS --------------------------------------------------
-- T1: one INSERT across two orders (expect order 100 = 3500, order 200 = 400)
INSERT INTO orders_line (line_id, order_id, qty, unit_price)
VALUES (1, 100, 2, 1000), (2, 100, 3, 500), (3, 200, 1, 400);
SELECT order_id, total_amount FROM orders_hdr ORDER BY order_id;
SELECT customer_id, credit_limit, current_exposure FROM customers_tier ORDER BY customer_id;

-- T2: push customer 1 over the limit (expect "Credit limit exceeded for Customer 1")
CALL sp_try_update_qty(1, 20);
SELECT line_id, qty FROM orders_line WHERE line_id = 1;          -- still 2

-- T3: cancel a line (expect order 100 = 2000)
UPDATE orders_line SET line_status = 'CANCELLED' WHERE line_id = 2;
SELECT order_id, total_amount FROM orders_hdr ORDER BY order_id;

-- T4: one UPDATE across both orders (expect 100 = 2200, 200 = 500)
UPDATE orders_line SET unit_price = unit_price + 100
WHERE line_id > 0 AND line_status = 'OPEN';
SELECT order_id, total_amount FROM orders_hdr ORDER BY order_id;

-- T5: customer 2 over its 500 limit (expect "Credit limit exceeded for Customer 2")
CALL sp_try_update_qty(3, 2);

-- FINAL STATE (expect exposure 1 = 2200, 2 = 500, equal to sum_of_orders)
SELECT c.customer_id, c.credit_limit, c.current_exposure,
       (SELECT SUM(h.total_amount) FROM orders_hdr h WHERE h.customer_id = c.customer_id) AS sum_of_orders
FROM customers_tier c ORDER BY c.customer_id;
