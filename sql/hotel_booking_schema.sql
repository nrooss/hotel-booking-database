--
-- PostgreSQL database dump
--

\restrict Fwb1IsOdIPphmwNcL74CFJCIIEn6ubA2q8ayOTmZ8pydKg4jf4KTW1QJQuM6WKX

-- Dumped from database version 19.0
-- Dumped by pg_dump version 19.0

-- Started on 2026-12-23 02:30:22

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- TOC entry 2 (class 3079 OID 16451)
-- Name: btree_gist; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS btree_gist WITH SCHEMA public;


--
-- TOC entry 5465 (class 0 OID 0)
-- Dependencies: 2
-- Name: EXTENSION btree_gist; Type: COMMENT; Schema: -; Owner: 
--

COMMENT ON EXTENSION btree_gist IS 'support for indexing common datatypes in GiST';


--
-- TOC entry 486 (class 1255 OID 17405)
-- Name: add_primary_booking_guest(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.add_primary_booking_guest() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    INSERT INTO booking_guests (
        booking_id,
        guest_id,
        is_primary
    )
    VALUES (
        NEW.booking_id,
        NEW.guest_id,
        TRUE
    )
    ON CONFLICT (booking_id, guest_id)
    DO NOTHING;

    RETURN NEW;
END;
$$;


ALTER FUNCTION public.add_primary_booking_guest() OWNER TO postgres;

--
-- TOC entry 487 (class 1255 OID 17421)
-- Name: calculate_booking_price(integer, date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.calculate_booking_price(p_room_id integer, p_check_in date, p_check_out date) RETURNS numeric
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_price NUMERIC(10,2);
    v_nights INT;
BEGIN
    IF p_check_out <= p_check_in THEN
        RAISE EXCEPTION 'Дата выезда должна быть позже даты заезда';
    END IF;

    SELECT price_per_night
    INTO v_price
    FROM rooms
    WHERE room_id = p_room_id
      AND status = 'available';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Номер не найден или недоступен';
    END IF;

    v_nights := p_check_out - p_check_in;

    RETURN v_price * v_nights;
END;
$$;


ALTER FUNCTION public.calculate_booking_price(p_room_id integer, p_check_in date, p_check_out date) OWNER TO postgres;

--
-- TOC entry 488 (class 1255 OID 17422)
-- Name: check_room_availability(integer, date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.check_room_availability(p_room_id integer, p_check_in date, p_check_out date) RETURNS boolean
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_room_status VARCHAR(20);
BEGIN
    IF p_check_out <= p_check_in THEN
        RAISE EXCEPTION 'Дата выезда должна быть позже даты заезда';
    END IF;

    SELECT status
    INTO v_room_status
    FROM rooms
    WHERE room_id = p_room_id;

    IF NOT FOUND OR v_room_status <> 'available' THEN
        RETURN FALSE;
    END IF;

    RETURN NOT EXISTS (
        SELECT 1
        FROM bookings b
        WHERE b.room_id = p_room_id
          AND b.status IN ('pending', 'confirmed')
          AND b.check_in < p_check_out
          AND b.check_out > p_check_in
    );
END;
$$;


ALTER FUNCTION public.check_room_availability(p_room_id integer, p_check_in date, p_check_out date) OWNER TO postgres;

--
-- TOC entry 490 (class 1255 OID 17424)
-- Name: get_paid_amount(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.get_paid_amount(p_booking_id integer) RETURNS numeric
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_total NUMERIC(10,2);
BEGIN
    SELECT COALESCE(SUM(amount), 0)
    INTO v_total
    FROM payments
    WHERE booking_id = p_booking_id
      AND status = 'completed';

    RETURN v_total;
END;
$$;


ALTER FUNCTION public.get_paid_amount(p_booking_id integer) OWNER TO postgres;

--
-- TOC entry 485 (class 1255 OID 17403)
-- Name: log_booking_audit(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.log_booking_audit() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    INSERT INTO audit_log (
        table_name,
        record_id,
        operation,
        changed_at,
        changed_by,
        old_data,
        new_data
    )
    VALUES (
        TG_TABLE_NAME,
        COALESCE(NEW.booking_id, OLD.booking_id),
        TG_OP,
        CURRENT_TIMESTAMP,
        CURRENT_USER,
        CASE
            WHEN TG_OP IN ('UPDATE', 'DELETE')
            THEN to_jsonb(OLD)
        END,
        CASE
            WHEN TG_OP IN ('INSERT', 'UPDATE')
            THEN to_jsonb(NEW)
        END
    );

    RETURN COALESCE(NEW, OLD);
END;
$$;


ALTER FUNCTION public.log_booking_audit() OWNER TO postgres;

--
-- TOC entry 484 (class 1255 OID 17401)
-- Name: log_booking_status(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.log_booking_status() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF OLD.status IS DISTINCT FROM NEW.status THEN
        INSERT INTO booking_status_history (
            booking_id,
            old_status,
            new_status,
            changed_at
        )
        VALUES (
            NEW.booking_id,
            OLD.status,
            NEW.status,
            CURRENT_TIMESTAMP
        );
    END IF;

    RETURN NEW;
END;
$$;


ALTER FUNCTION public.log_booking_status() OWNER TO postgres;

--
-- TOC entry 489 (class 1255 OID 17423)
-- Name: register_payment(integer, numeric, character varying); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.register_payment(p_booking_id integer, p_amount numeric, p_payment_method character varying) RETURNS integer
    LANGUAGE plpgsql
    AS $$
DECLARE
    v_payment_id INT;
    v_booking_status VARCHAR(20);
BEGIN
    IF p_amount <= 0 THEN
        RAISE EXCEPTION 'Сумма платежа должна быть больше нуля';
    END IF;

    IF p_payment_method NOT IN ('cash', 'card', 'bank_transfer') THEN
        RAISE EXCEPTION 'Недопустимый способ оплаты';
    END IF;

    SELECT status
    INTO v_booking_status
    FROM bookings
    WHERE booking_id = p_booking_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Бронирование не найдено';
    END IF;

    IF v_booking_status = 'cancelled' THEN
        RAISE EXCEPTION 'Нельзя оплатить отменённое бронирование';
    END IF;

    INSERT INTO payments (
        booking_id,
        amount,
        payment_method,
        status
    )
    VALUES (
        p_booking_id,
        p_amount,
        p_payment_method,
        'completed'
    )
    RETURNING payment_id INTO v_payment_id;

    RETURN v_payment_id;
END;
$$;


ALTER FUNCTION public.register_payment(p_booking_id integer, p_amount numeric, p_payment_method character varying) OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- TOC entry 245 (class 1259 OID 17275)
-- Name: app_roles; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.app_roles (
    role_id integer NOT NULL,
    role_name character varying(50) NOT NULL,
    description text
);


ALTER TABLE public.app_roles OWNER TO postgres;

--
-- TOC entry 244 (class 1259 OID 17274)
-- Name: app_roles_role_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.app_roles_role_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.app_roles_role_id_seq OWNER TO postgres;

--
-- TOC entry 5467 (class 0 OID 0)
-- Dependencies: 244
-- Name: app_roles_role_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.app_roles_role_id_seq OWNED BY public.app_roles.role_id;


--
-- TOC entry 250 (class 1259 OID 17326)
-- Name: audit_log; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.audit_log (
    audit_id integer NOT NULL,
    table_name character varying(100) NOT NULL,
    record_id integer NOT NULL,
    operation character varying(20) NOT NULL,
    changed_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    changed_by character varying(100),
    old_data jsonb,
    new_data jsonb
);


ALTER TABLE public.audit_log OWNER TO postgres;

--
-- TOC entry 249 (class 1259 OID 17325)
-- Name: audit_log_audit_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.audit_log_audit_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.audit_log_audit_id_seq OWNER TO postgres;

--
-- TOC entry 5470 (class 0 OID 0)
-- Dependencies: 249
-- Name: audit_log_audit_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.audit_log_audit_id_seq OWNED BY public.audit_log.audit_id;


--
-- TOC entry 253 (class 1259 OID 17380)
-- Name: booking_guests; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.booking_guests (
    booking_id integer NOT NULL,
    guest_id integer NOT NULL,
    is_primary boolean DEFAULT false
);


ALTER TABLE public.booking_guests OWNER TO postgres;

--
-- TOC entry 251 (class 1259 OID 17339)
-- Name: booking_rooms; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.booking_rooms (
    booking_id integer NOT NULL,
    room_id integer NOT NULL,
    price_per_night numeric(10,2) NOT NULL,
    CONSTRAINT booking_rooms_price_per_night_check CHECK ((price_per_night > (0)::numeric))
);


ALTER TABLE public.booking_rooms OWNER TO postgres;

--
-- TOC entry 252 (class 1259 OID 17358)
-- Name: booking_services; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.booking_services (
    booking_id integer NOT NULL,
    service_id integer NOT NULL,
    quantity integer DEFAULT 1 NOT NULL,
    unit_price numeric(10,2) NOT NULL,
    CONSTRAINT booking_services_quantity_check CHECK ((quantity > 0)),
    CONSTRAINT booking_services_unit_price_check CHECK ((unit_price >= (0)::numeric))
);


ALTER TABLE public.booking_services OWNER TO postgres;

--
-- TOC entry 248 (class 1259 OID 17305)
-- Name: booking_status_history; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.booking_status_history (
    history_id integer NOT NULL,
    booking_id integer NOT NULL,
    old_status character varying(20),
    new_status character varying(20) NOT NULL,
    changed_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    changed_by integer
);


ALTER TABLE public.booking_status_history OWNER TO postgres;

--
-- TOC entry 247 (class 1259 OID 17304)
-- Name: booking_status_history_history_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.booking_status_history_history_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.booking_status_history_history_id_seq OWNER TO postgres;

--
-- TOC entry 5476 (class 0 OID 0)
-- Dependencies: 247
-- Name: booking_status_history_history_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.booking_status_history_history_id_seq OWNED BY public.booking_status_history.history_id;


--
-- TOC entry 231 (class 1259 OID 16424)
-- Name: bookings; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.bookings (
    booking_id integer NOT NULL,
    guest_id integer NOT NULL,
    room_id integer NOT NULL,
    check_in date NOT NULL,
    check_out date NOT NULL,
    total_price numeric(10,2) NOT NULL,
    status character varying(20) DEFAULT 'confirmed'::character varying,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT bookings_check CHECK ((check_out > check_in)),
    CONSTRAINT bookings_status_check CHECK (((status)::text = ANY ((ARRAY['pending'::character varying, 'confirmed'::character varying, 'cancelled'::character varying, 'completed'::character varying])::text[]))),
    CONSTRAINT bookings_total_price_check CHECK ((total_price >= (0)::numeric))
);


ALTER TABLE public.bookings OWNER TO postgres;

--
-- TOC entry 230 (class 1259 OID 16423)
-- Name: bookings_booking_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.bookings_booking_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.bookings_booking_id_seq OWNER TO postgres;

--
-- TOC entry 5479 (class 0 OID 0)
-- Dependencies: 230
-- Name: bookings_booking_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.bookings_booking_id_seq OWNED BY public.bookings.booking_id;


--
-- TOC entry 227 (class 1259 OID 16392)
-- Name: guests; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.guests (
    guest_id integer NOT NULL,
    first_name character varying(50) NOT NULL,
    last_name character varying(50) NOT NULL,
    email character varying(100) NOT NULL,
    phone character varying(20),
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP
);


ALTER TABLE public.guests OWNER TO postgres;

--
-- TOC entry 226 (class 1259 OID 16391)
-- Name: guests_guest_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.guests_guest_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.guests_guest_id_seq OWNER TO postgres;

--
-- TOC entry 5482 (class 0 OID 0)
-- Dependencies: 226
-- Name: guests_guest_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.guests_guest_id_seq OWNED BY public.guests.guest_id;


--
-- TOC entry 233 (class 1259 OID 17180)
-- Name: hotels; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.hotels (
    hotel_id integer NOT NULL,
    hotel_name character varying(100) NOT NULL,
    city character varying(100) NOT NULL,
    address character varying(200) NOT NULL
);


ALTER TABLE public.hotels OWNER TO postgres;

--
-- TOC entry 232 (class 1259 OID 17179)
-- Name: hotels_hotel_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.hotels_hotel_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.hotels_hotel_id_seq OWNER TO postgres;

--
-- TOC entry 5485 (class 0 OID 0)
-- Dependencies: 232
-- Name: hotels_hotel_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.hotels_hotel_id_seq OWNED BY public.hotels.hotel_id;


--
-- TOC entry 241 (class 1259 OID 17240)
-- Name: payments; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.payments (
    payment_id integer NOT NULL,
    booking_id integer NOT NULL,
    amount numeric(10,2) NOT NULL,
    payment_date timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    payment_method character varying(30) NOT NULL,
    status character varying(20) DEFAULT 'pending'::character varying,
    CONSTRAINT payments_amount_check CHECK ((amount > (0)::numeric))
);


ALTER TABLE public.payments OWNER TO postgres;

--
-- TOC entry 240 (class 1259 OID 17239)
-- Name: payments_payment_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.payments_payment_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.payments_payment_id_seq OWNER TO postgres;

--
-- TOC entry 5488 (class 0 OID 0)
-- Dependencies: 240
-- Name: payments_payment_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.payments_payment_id_seq OWNED BY public.payments.payment_id;


--
-- TOC entry 237 (class 1259 OID 17209)
-- Name: rate_plans; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.rate_plans (
    rate_plan_id integer NOT NULL,
    plan_name character varying(100) NOT NULL,
    description text,
    price_multiplier numeric(5,2) NOT NULL,
    CONSTRAINT rate_plans_price_multiplier_check CHECK ((price_multiplier > (0)::numeric))
);


ALTER TABLE public.rate_plans OWNER TO postgres;

--
-- TOC entry 236 (class 1259 OID 17208)
-- Name: rate_plans_rate_plan_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.rate_plans_rate_plan_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.rate_plans_rate_plan_id_seq OWNER TO postgres;

--
-- TOC entry 5491 (class 0 OID 0)
-- Dependencies: 236
-- Name: rate_plans_rate_plan_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.rate_plans_rate_plan_id_seq OWNED BY public.rate_plans.rate_plan_id;


--
-- TOC entry 235 (class 1259 OID 17191)
-- Name: room_types; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.room_types (
    room_type_id integer NOT NULL,
    type_name character varying(50) NOT NULL,
    description text,
    parent_id integer
);


ALTER TABLE public.room_types OWNER TO postgres;

--
-- TOC entry 234 (class 1259 OID 17190)
-- Name: room_types_room_type_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.room_types_room_type_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.room_types_room_type_id_seq OWNER TO postgres;

--
-- TOC entry 5494 (class 0 OID 0)
-- Dependencies: 234
-- Name: room_types_room_type_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.room_types_room_type_id_seq OWNED BY public.room_types.room_type_id;


--
-- TOC entry 229 (class 1259 OID 16406)
-- Name: rooms; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.rooms (
    room_id integer NOT NULL,
    room_number character varying(10) NOT NULL,
    room_type character varying(30) NOT NULL,
    price_per_night numeric(10,2) NOT NULL,
    capacity integer NOT NULL,
    status character varying(20) DEFAULT 'available'::character varying,
    CONSTRAINT rooms_capacity_check CHECK ((capacity > 0)),
    CONSTRAINT rooms_price_per_night_check CHECK ((price_per_night > (0)::numeric)),
    CONSTRAINT rooms_status_check CHECK (((status)::text = ANY ((ARRAY['available'::character varying, 'maintenance'::character varying, 'inactive'::character varying])::text[])))
);


ALTER TABLE public.rooms OWNER TO postgres;

--
-- TOC entry 228 (class 1259 OID 16405)
-- Name: rooms_room_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.rooms_room_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.rooms_room_id_seq OWNER TO postgres;

--
-- TOC entry 5497 (class 0 OID 0)
-- Dependencies: 228
-- Name: rooms_room_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.rooms_room_id_seq OWNED BY public.rooms.room_id;


--
-- TOC entry 239 (class 1259 OID 17222)
-- Name: services; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.services (
    service_id integer NOT NULL,
    service_name character varying(100) NOT NULL,
    description text,
    price numeric(10,2) NOT NULL,
    parent_id integer,
    CONSTRAINT services_price_check CHECK ((price >= (0)::numeric))
);


ALTER TABLE public.services OWNER TO postgres;

--
-- TOC entry 238 (class 1259 OID 17221)
-- Name: services_service_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.services_service_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.services_service_id_seq OWNER TO postgres;

--
-- TOC entry 5500 (class 0 OID 0)
-- Dependencies: 238
-- Name: services_service_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.services_service_id_seq OWNED BY public.services.service_id;


--
-- TOC entry 243 (class 1259 OID 17259)
-- Name: user_accounts; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.user_accounts (
    user_id integer NOT NULL,
    username character varying(50) NOT NULL,
    password_hash text NOT NULL,
    created_at timestamp without time zone DEFAULT CURRENT_TIMESTAMP,
    is_active boolean DEFAULT true
);


ALTER TABLE public.user_accounts OWNER TO postgres;

--
-- TOC entry 242 (class 1259 OID 17258)
-- Name: user_accounts_user_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.user_accounts_user_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.user_accounts_user_id_seq OWNER TO postgres;

--
-- TOC entry 5503 (class 0 OID 0)
-- Dependencies: 242
-- Name: user_accounts_user_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.user_accounts_user_id_seq OWNED BY public.user_accounts.user_id;


--
-- TOC entry 246 (class 1259 OID 17287)
-- Name: user_roles; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.user_roles (
    user_id integer NOT NULL,
    role_id integer NOT NULL
);


ALTER TABLE public.user_roles OWNER TO postgres;

--
-- TOC entry 255 (class 1259 OID 17412)
-- Name: v_available_rooms; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_available_rooms AS
 SELECT room_id,
    room_number,
    room_type,
    price_per_night,
    capacity
   FROM public.rooms
  WHERE ((status)::text = 'available'::text);


ALTER VIEW public.v_available_rooms OWNER TO postgres;

--
-- TOC entry 254 (class 1259 OID 17407)
-- Name: v_booking_details; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_booking_details AS
 SELECT b.booking_id,
    g.first_name,
    g.last_name,
    g.email,
    r.room_number,
    r.room_type,
    b.check_in,
    b.check_out,
    b.total_price,
    b.status
   FROM ((public.bookings b
     JOIN public.guests g ON ((b.guest_id = g.guest_id)))
     JOIN public.rooms r ON ((b.room_id = r.room_id)));


ALTER VIEW public.v_booking_details OWNER TO postgres;

--
-- TOC entry 257 (class 1259 OID 17425)
-- Name: v_booking_financial_report; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_booking_financial_report AS
 SELECT b.booking_id,
    g.first_name,
    g.last_name,
    b.total_price,
    COALESCE(sum(
        CASE
            WHEN ((p.status)::text = 'completed'::text) THEN p.amount
            ELSE (0)::numeric
        END), (0)::numeric) AS paid_amount,
    (b.total_price - COALESCE(sum(
        CASE
            WHEN ((p.status)::text = 'completed'::text) THEN p.amount
            ELSE (0)::numeric
        END), (0)::numeric)) AS remaining_amount
   FROM ((public.bookings b
     JOIN public.guests g ON ((g.guest_id = b.guest_id)))
     LEFT JOIN public.payments p ON ((p.booking_id = b.booking_id)))
  GROUP BY b.booking_id, g.first_name, g.last_name, b.total_price;


ALTER VIEW public.v_booking_financial_report OWNER TO postgres;

--
-- TOC entry 260 (class 1259 OID 17450)
-- Name: v_booking_services_report; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_booking_services_report AS
 SELECT b.booking_id,
    g.first_name,
    g.last_name,
    s.service_name,
    bs.quantity,
    bs.unit_price,
    ((bs.quantity)::numeric * bs.unit_price) AS service_total,
    b.status AS booking_status
   FROM (((public.booking_services bs
     JOIN public.bookings b ON ((b.booking_id = bs.booking_id)))
     JOIN public.guests g ON ((g.guest_id = b.guest_id)))
     JOIN public.services s ON ((s.service_id = bs.service_id)));


ALTER VIEW public.v_booking_services_report OWNER TO postgres;

--
-- TOC entry 256 (class 1259 OID 17416)
-- Name: v_guest_booking_stats; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_guest_booking_stats AS
 SELECT g.guest_id,
    g.first_name,
    g.last_name,
    count(b.booking_id) AS booking_count,
    COALESCE(sum(b.total_price), (0)::numeric) AS total_booking_amount
   FROM (public.guests g
     LEFT JOIN public.bookings b ON ((g.guest_id = b.guest_id)))
  GROUP BY g.guest_id, g.first_name, g.last_name;


ALTER VIEW public.v_guest_booking_stats OWNER TO postgres;

--
-- TOC entry 259 (class 1259 OID 17445)
-- Name: v_monthly_revenue; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_monthly_revenue AS
 SELECT (date_trunc('month'::text, created_at))::date AS booking_month,
    count(*) AS booking_count,
    sum(total_price) AS total_booking_amount
   FROM public.bookings
  WHERE ((status)::text = ANY ((ARRAY['confirmed'::character varying, 'completed'::character varying])::text[]))
  GROUP BY (date_trunc('month'::text, created_at))
  ORDER BY ((date_trunc('month'::text, created_at))::date);


ALTER VIEW public.v_monthly_revenue OWNER TO postgres;

--
-- TOC entry 258 (class 1259 OID 17439)
-- Name: v_room_occupancy; Type: VIEW; Schema: public; Owner: postgres
--

CREATE VIEW public.v_room_occupancy AS
 SELECT r.room_id,
    r.room_number,
    r.room_type,
    r.status AS room_status,
    count(b.booking_id) FILTER (WHERE ((b.status)::text = ANY ((ARRAY['confirmed'::character varying, 'completed'::character varying])::text[]))) AS total_bookings,
    COALESCE(sum((b.check_out - b.check_in)) FILTER (WHERE ((b.status)::text = ANY ((ARRAY['confirmed'::character varying, 'completed'::character varying])::text[]))), (0)::bigint) AS total_booked_nights,
    COALESCE(sum(b.total_price) FILTER (WHERE ((b.status)::text = ANY ((ARRAY['confirmed'::character varying, 'completed'::character varying])::text[]))), (0)::numeric) AS total_revenue
   FROM (public.rooms r
     LEFT JOIN public.bookings b ON ((b.room_id = r.room_id)))
  GROUP BY r.room_id, r.room_number, r.room_type, r.status;


ALTER VIEW public.v_room_occupancy OWNER TO postgres;

--
-- TOC entry 5212 (class 2604 OID 17278)
-- Name: app_roles role_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.app_roles ALTER COLUMN role_id SET DEFAULT nextval('public.app_roles_role_id_seq'::regclass);


--
-- TOC entry 5215 (class 2604 OID 17329)
-- Name: audit_log audit_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.audit_log ALTER COLUMN audit_id SET DEFAULT nextval('public.audit_log_audit_id_seq'::regclass);


--
-- TOC entry 5213 (class 2604 OID 17308)
-- Name: booking_status_history history_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_status_history ALTER COLUMN history_id SET DEFAULT nextval('public.booking_status_history_history_id_seq'::regclass);


--
-- TOC entry 5199 (class 2604 OID 16427)
-- Name: bookings booking_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bookings ALTER COLUMN booking_id SET DEFAULT nextval('public.bookings_booking_id_seq'::regclass);


--
-- TOC entry 5195 (class 2604 OID 16395)
-- Name: guests guest_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.guests ALTER COLUMN guest_id SET DEFAULT nextval('public.guests_guest_id_seq'::regclass);


--
-- TOC entry 5202 (class 2604 OID 17183)
-- Name: hotels hotel_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.hotels ALTER COLUMN hotel_id SET DEFAULT nextval('public.hotels_hotel_id_seq'::regclass);


--
-- TOC entry 5206 (class 2604 OID 17243)
-- Name: payments payment_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments ALTER COLUMN payment_id SET DEFAULT nextval('public.payments_payment_id_seq'::regclass);


--
-- TOC entry 5204 (class 2604 OID 17212)
-- Name: rate_plans rate_plan_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rate_plans ALTER COLUMN rate_plan_id SET DEFAULT nextval('public.rate_plans_rate_plan_id_seq'::regclass);


--
-- TOC entry 5203 (class 2604 OID 17194)
-- Name: room_types room_type_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.room_types ALTER COLUMN room_type_id SET DEFAULT nextval('public.room_types_room_type_id_seq'::regclass);


--
-- TOC entry 5197 (class 2604 OID 16409)
-- Name: rooms room_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rooms ALTER COLUMN room_id SET DEFAULT nextval('public.rooms_room_id_seq'::regclass);


--
-- TOC entry 5205 (class 2604 OID 17225)
-- Name: services service_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.services ALTER COLUMN service_id SET DEFAULT nextval('public.services_service_id_seq'::regclass);


--
-- TOC entry 5209 (class 2604 OID 17262)
-- Name: user_accounts user_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_accounts ALTER COLUMN user_id SET DEFAULT nextval('public.user_accounts_user_id_seq'::regclass);


--
-- TOC entry 5266 (class 2606 OID 17284)
-- Name: app_roles app_roles_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.app_roles
    ADD CONSTRAINT app_roles_pkey PRIMARY KEY (role_id);


--
-- TOC entry 5268 (class 2606 OID 17286)
-- Name: app_roles app_roles_role_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.app_roles
    ADD CONSTRAINT app_roles_role_name_key UNIQUE (role_name);


--
-- TOC entry 5274 (class 2606 OID 17338)
-- Name: audit_log audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.audit_log
    ADD CONSTRAINT audit_log_pkey PRIMARY KEY (audit_id);


--
-- TOC entry 5280 (class 2606 OID 17387)
-- Name: booking_guests booking_guests_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_guests
    ADD CONSTRAINT booking_guests_pkey PRIMARY KEY (booking_id, guest_id);


--
-- TOC entry 5276 (class 2606 OID 17347)
-- Name: booking_rooms booking_rooms_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_rooms
    ADD CONSTRAINT booking_rooms_pkey PRIMARY KEY (booking_id, room_id);


--
-- TOC entry 5278 (class 2606 OID 17369)
-- Name: booking_services booking_services_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_services
    ADD CONSTRAINT booking_services_pkey PRIMARY KEY (booking_id, service_id);


--
-- TOC entry 5272 (class 2606 OID 17314)
-- Name: booking_status_history booking_status_history_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_status_history
    ADD CONSTRAINT booking_status_history_pkey PRIMARY KEY (history_id);


--
-- TOC entry 5241 (class 2606 OID 16440)
-- Name: bookings bookings_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bookings
    ADD CONSTRAINT bookings_pkey PRIMARY KEY (booking_id);


--
-- TOC entry 5232 (class 2606 OID 16404)
-- Name: guests guests_email_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.guests
    ADD CONSTRAINT guests_email_key UNIQUE (email);


--
-- TOC entry 5234 (class 2606 OID 16402)
-- Name: guests guests_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.guests
    ADD CONSTRAINT guests_pkey PRIMARY KEY (guest_id);


--
-- TOC entry 5249 (class 2606 OID 17189)
-- Name: hotels hotels_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.hotels
    ADD CONSTRAINT hotels_pkey PRIMARY KEY (hotel_id);


--
-- TOC entry 5247 (class 2606 OID 17178)
-- Name: bookings no_overlapping_room_bookings; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bookings
    ADD CONSTRAINT no_overlapping_room_bookings EXCLUDE USING gist (room_id WITH =, daterange(check_in, check_out, '[)'::text) WITH &&) WHERE (((status)::text = ANY ((ARRAY['pending'::character varying, 'confirmed'::character varying])::text[])));


--
-- TOC entry 5260 (class 2606 OID 17252)
-- Name: payments payments_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_pkey PRIMARY KEY (payment_id);


--
-- TOC entry 5255 (class 2606 OID 17220)
-- Name: rate_plans rate_plans_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rate_plans
    ADD CONSTRAINT rate_plans_pkey PRIMARY KEY (rate_plan_id);


--
-- TOC entry 5251 (class 2606 OID 17200)
-- Name: room_types room_types_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.room_types
    ADD CONSTRAINT room_types_pkey PRIMARY KEY (room_type_id);


--
-- TOC entry 5253 (class 2606 OID 17202)
-- Name: room_types room_types_type_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.room_types
    ADD CONSTRAINT room_types_type_name_key UNIQUE (type_name);


--
-- TOC entry 5237 (class 2606 OID 16420)
-- Name: rooms rooms_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_pkey PRIMARY KEY (room_id);


--
-- TOC entry 5239 (class 2606 OID 16422)
-- Name: rooms rooms_room_number_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_room_number_key UNIQUE (room_number);


--
-- TOC entry 5257 (class 2606 OID 17233)
-- Name: services services_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.services
    ADD CONSTRAINT services_pkey PRIMARY KEY (service_id);


--
-- TOC entry 5262 (class 2606 OID 17271)
-- Name: user_accounts user_accounts_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_accounts
    ADD CONSTRAINT user_accounts_pkey PRIMARY KEY (user_id);


--
-- TOC entry 5264 (class 2606 OID 17273)
-- Name: user_accounts user_accounts_username_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_accounts
    ADD CONSTRAINT user_accounts_username_key UNIQUE (username);


--
-- TOC entry 5270 (class 2606 OID 17293)
-- Name: user_roles user_roles_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_pkey PRIMARY KEY (user_id, role_id);


--
-- TOC entry 5242 (class 1259 OID 17435)
-- Name: idx_bookings_dates; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_bookings_dates ON public.bookings USING btree (check_in, check_out);


--
-- TOC entry 5243 (class 1259 OID 17433)
-- Name: idx_bookings_guest_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_bookings_guest_id ON public.bookings USING btree (guest_id);


--
-- TOC entry 5244 (class 1259 OID 17434)
-- Name: idx_bookings_room_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_bookings_room_id ON public.bookings USING btree (room_id);


--
-- TOC entry 5245 (class 1259 OID 17436)
-- Name: idx_bookings_status; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_bookings_status ON public.bookings USING btree (status);


--
-- TOC entry 5235 (class 1259 OID 17438)
-- Name: idx_guests_last_name; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_guests_last_name ON public.guests USING btree (last_name);


--
-- TOC entry 5258 (class 1259 OID 17437)
-- Name: idx_payments_booking_id; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_payments_booking_id ON public.payments USING btree (booking_id);


--
-- TOC entry 5296 (class 2620 OID 17406)
-- Name: bookings trg_add_primary_booking_guest; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_add_primary_booking_guest AFTER INSERT ON public.bookings FOR EACH ROW EXECUTE FUNCTION public.add_primary_booking_guest();


--
-- TOC entry 5297 (class 2620 OID 17404)
-- Name: bookings trg_booking_audit; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_booking_audit AFTER INSERT OR DELETE OR UPDATE ON public.bookings FOR EACH ROW EXECUTE FUNCTION public.log_booking_audit();


--
-- TOC entry 5298 (class 2620 OID 17402)
-- Name: bookings trg_booking_status_history; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_booking_status_history AFTER UPDATE OF status ON public.bookings FOR EACH ROW EXECUTE FUNCTION public.log_booking_status();


--
-- TOC entry 5294 (class 2606 OID 17388)
-- Name: booking_guests booking_guests_booking_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_guests
    ADD CONSTRAINT booking_guests_booking_id_fkey FOREIGN KEY (booking_id) REFERENCES public.bookings(booking_id) ON DELETE CASCADE;


--
-- TOC entry 5295 (class 2606 OID 17393)
-- Name: booking_guests booking_guests_guest_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_guests
    ADD CONSTRAINT booking_guests_guest_id_fkey FOREIGN KEY (guest_id) REFERENCES public.guests(guest_id);


--
-- TOC entry 5290 (class 2606 OID 17348)
-- Name: booking_rooms booking_rooms_booking_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_rooms
    ADD CONSTRAINT booking_rooms_booking_id_fkey FOREIGN KEY (booking_id) REFERENCES public.bookings(booking_id) ON DELETE CASCADE;


--
-- TOC entry 5291 (class 2606 OID 17353)
-- Name: booking_rooms booking_rooms_room_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_rooms
    ADD CONSTRAINT booking_rooms_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(room_id);


--
-- TOC entry 5292 (class 2606 OID 17370)
-- Name: booking_services booking_services_booking_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_services
    ADD CONSTRAINT booking_services_booking_id_fkey FOREIGN KEY (booking_id) REFERENCES public.bookings(booking_id) ON DELETE CASCADE;


--
-- TOC entry 5293 (class 2606 OID 17375)
-- Name: booking_services booking_services_service_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_services
    ADD CONSTRAINT booking_services_service_id_fkey FOREIGN KEY (service_id) REFERENCES public.services(service_id);


--
-- TOC entry 5288 (class 2606 OID 17315)
-- Name: booking_status_history booking_status_history_booking_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_status_history
    ADD CONSTRAINT booking_status_history_booking_id_fkey FOREIGN KEY (booking_id) REFERENCES public.bookings(booking_id);


--
-- TOC entry 5289 (class 2606 OID 17320)
-- Name: booking_status_history booking_status_history_changed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.booking_status_history
    ADD CONSTRAINT booking_status_history_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.user_accounts(user_id);


--
-- TOC entry 5281 (class 2606 OID 16441)
-- Name: bookings fk_guest; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bookings
    ADD CONSTRAINT fk_guest FOREIGN KEY (guest_id) REFERENCES public.guests(guest_id);


--
-- TOC entry 5282 (class 2606 OID 16446)
-- Name: bookings fk_room; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bookings
    ADD CONSTRAINT fk_room FOREIGN KEY (room_id) REFERENCES public.rooms(room_id);


--
-- TOC entry 5285 (class 2606 OID 17253)
-- Name: payments payments_booking_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_booking_id_fkey FOREIGN KEY (booking_id) REFERENCES public.bookings(booking_id);


--
-- TOC entry 5283 (class 2606 OID 17203)
-- Name: room_types room_types_parent_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.room_types
    ADD CONSTRAINT room_types_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES public.room_types(room_type_id);


--
-- TOC entry 5284 (class 2606 OID 17234)
-- Name: services services_parent_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.services
    ADD CONSTRAINT services_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES public.services(service_id);


--
-- TOC entry 5286 (class 2606 OID 17299)
-- Name: user_roles user_roles_role_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.app_roles(role_id);


--
-- TOC entry 5287 (class 2606 OID 17294)
-- Name: user_roles user_roles_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.user_roles
    ADD CONSTRAINT user_roles_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.user_accounts(user_id);


--
-- TOC entry 5464 (class 0 OID 0)
-- Dependencies: 6
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: pg_database_owner
--

GRANT USAGE ON SCHEMA public TO hotel_admin;
GRANT USAGE ON SCHEMA public TO hotel_manager;
GRANT USAGE ON SCHEMA public TO hotel_viewer;


--
-- TOC entry 5466 (class 0 OID 0)
-- Dependencies: 245
-- Name: TABLE app_roles; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.app_roles TO hotel_admin;
GRANT SELECT ON TABLE public.app_roles TO hotel_manager;
GRANT SELECT ON TABLE public.app_roles TO hotel_viewer;


--
-- TOC entry 5468 (class 0 OID 0)
-- Dependencies: 244
-- Name: SEQUENCE app_roles_role_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.app_roles_role_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.app_roles_role_id_seq TO hotel_manager;


--
-- TOC entry 5469 (class 0 OID 0)
-- Dependencies: 250
-- Name: TABLE audit_log; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.audit_log TO hotel_admin;
GRANT SELECT ON TABLE public.audit_log TO hotel_manager;
GRANT SELECT ON TABLE public.audit_log TO hotel_viewer;


--
-- TOC entry 5471 (class 0 OID 0)
-- Dependencies: 249
-- Name: SEQUENCE audit_log_audit_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.audit_log_audit_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.audit_log_audit_id_seq TO hotel_manager;


--
-- TOC entry 5472 (class 0 OID 0)
-- Dependencies: 253
-- Name: TABLE booking_guests; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.booking_guests TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.booking_guests TO hotel_manager;
GRANT SELECT ON TABLE public.booking_guests TO hotel_viewer;


--
-- TOC entry 5473 (class 0 OID 0)
-- Dependencies: 251
-- Name: TABLE booking_rooms; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.booking_rooms TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.booking_rooms TO hotel_manager;
GRANT SELECT ON TABLE public.booking_rooms TO hotel_viewer;


--
-- TOC entry 5474 (class 0 OID 0)
-- Dependencies: 252
-- Name: TABLE booking_services; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.booking_services TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.booking_services TO hotel_manager;
GRANT SELECT ON TABLE public.booking_services TO hotel_viewer;


--
-- TOC entry 5475 (class 0 OID 0)
-- Dependencies: 248
-- Name: TABLE booking_status_history; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.booking_status_history TO hotel_admin;
GRANT SELECT ON TABLE public.booking_status_history TO hotel_manager;
GRANT SELECT ON TABLE public.booking_status_history TO hotel_viewer;


--
-- TOC entry 5477 (class 0 OID 0)
-- Dependencies: 247
-- Name: SEQUENCE booking_status_history_history_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.booking_status_history_history_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.booking_status_history_history_id_seq TO hotel_manager;


--
-- TOC entry 5478 (class 0 OID 0)
-- Dependencies: 231
-- Name: TABLE bookings; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.bookings TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.bookings TO hotel_manager;
GRANT SELECT ON TABLE public.bookings TO hotel_viewer;


--
-- TOC entry 5480 (class 0 OID 0)
-- Dependencies: 230
-- Name: SEQUENCE bookings_booking_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.bookings_booking_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.bookings_booking_id_seq TO hotel_manager;


--
-- TOC entry 5481 (class 0 OID 0)
-- Dependencies: 227
-- Name: TABLE guests; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.guests TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.guests TO hotel_manager;
GRANT SELECT ON TABLE public.guests TO hotel_viewer;


--
-- TOC entry 5483 (class 0 OID 0)
-- Dependencies: 226
-- Name: SEQUENCE guests_guest_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.guests_guest_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.guests_guest_id_seq TO hotel_manager;


--
-- TOC entry 5484 (class 0 OID 0)
-- Dependencies: 233
-- Name: TABLE hotels; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.hotels TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.hotels TO hotel_manager;
GRANT SELECT ON TABLE public.hotels TO hotel_viewer;


--
-- TOC entry 5486 (class 0 OID 0)
-- Dependencies: 232
-- Name: SEQUENCE hotels_hotel_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.hotels_hotel_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.hotels_hotel_id_seq TO hotel_manager;


--
-- TOC entry 5487 (class 0 OID 0)
-- Dependencies: 241
-- Name: TABLE payments; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.payments TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.payments TO hotel_manager;
GRANT SELECT ON TABLE public.payments TO hotel_viewer;


--
-- TOC entry 5489 (class 0 OID 0)
-- Dependencies: 240
-- Name: SEQUENCE payments_payment_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.payments_payment_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.payments_payment_id_seq TO hotel_manager;


--
-- TOC entry 5490 (class 0 OID 0)
-- Dependencies: 237
-- Name: TABLE rate_plans; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.rate_plans TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.rate_plans TO hotel_manager;
GRANT SELECT ON TABLE public.rate_plans TO hotel_viewer;


--
-- TOC entry 5492 (class 0 OID 0)
-- Dependencies: 236
-- Name: SEQUENCE rate_plans_rate_plan_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.rate_plans_rate_plan_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.rate_plans_rate_plan_id_seq TO hotel_manager;


--
-- TOC entry 5493 (class 0 OID 0)
-- Dependencies: 235
-- Name: TABLE room_types; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.room_types TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.room_types TO hotel_manager;
GRANT SELECT ON TABLE public.room_types TO hotel_viewer;


--
-- TOC entry 5495 (class 0 OID 0)
-- Dependencies: 234
-- Name: SEQUENCE room_types_room_type_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.room_types_room_type_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.room_types_room_type_id_seq TO hotel_manager;


--
-- TOC entry 5496 (class 0 OID 0)
-- Dependencies: 229
-- Name: TABLE rooms; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.rooms TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.rooms TO hotel_manager;
GRANT SELECT ON TABLE public.rooms TO hotel_viewer;


--
-- TOC entry 5498 (class 0 OID 0)
-- Dependencies: 228
-- Name: SEQUENCE rooms_room_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.rooms_room_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.rooms_room_id_seq TO hotel_manager;


--
-- TOC entry 5499 (class 0 OID 0)
-- Dependencies: 239
-- Name: TABLE services; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.services TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.services TO hotel_manager;
GRANT SELECT ON TABLE public.services TO hotel_viewer;


--
-- TOC entry 5501 (class 0 OID 0)
-- Dependencies: 238
-- Name: SEQUENCE services_service_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.services_service_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.services_service_id_seq TO hotel_manager;


--
-- TOC entry 5502 (class 0 OID 0)
-- Dependencies: 243
-- Name: TABLE user_accounts; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.user_accounts TO hotel_admin;
GRANT SELECT ON TABLE public.user_accounts TO hotel_manager;
GRANT SELECT ON TABLE public.user_accounts TO hotel_viewer;


--
-- TOC entry 5504 (class 0 OID 0)
-- Dependencies: 242
-- Name: SEQUENCE user_accounts_user_id_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.user_accounts_user_id_seq TO hotel_admin;
GRANT SELECT,USAGE ON SEQUENCE public.user_accounts_user_id_seq TO hotel_manager;


--
-- TOC entry 5505 (class 0 OID 0)
-- Dependencies: 246
-- Name: TABLE user_roles; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.user_roles TO hotel_admin;
GRANT SELECT ON TABLE public.user_roles TO hotel_manager;
GRANT SELECT ON TABLE public.user_roles TO hotel_viewer;


--
-- TOC entry 5506 (class 0 OID 0)
-- Dependencies: 255
-- Name: TABLE v_available_rooms; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.v_available_rooms TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.v_available_rooms TO hotel_manager;
GRANT SELECT ON TABLE public.v_available_rooms TO hotel_viewer;


--
-- TOC entry 5507 (class 0 OID 0)
-- Dependencies: 254
-- Name: TABLE v_booking_details; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.v_booking_details TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.v_booking_details TO hotel_manager;
GRANT SELECT ON TABLE public.v_booking_details TO hotel_viewer;


--
-- TOC entry 5508 (class 0 OID 0)
-- Dependencies: 257
-- Name: TABLE v_booking_financial_report; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.v_booking_financial_report TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.v_booking_financial_report TO hotel_manager;
GRANT SELECT ON TABLE public.v_booking_financial_report TO hotel_viewer;


--
-- TOC entry 5509 (class 0 OID 0)
-- Dependencies: 256
-- Name: TABLE v_guest_booking_stats; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.v_guest_booking_stats TO hotel_admin;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.v_guest_booking_stats TO hotel_manager;
GRANT SELECT ON TABLE public.v_guest_booking_stats TO hotel_viewer;


-- Completed on 2026-12-23 02:30:22

--
-- PostgreSQL database dump complete
--

\unrestrict Fwb1IsOdIPphmwNcL74CFJCIIEn6ubA2q8ayOTmZ8pydKg4jf4KTW1QJQuM6WKX

