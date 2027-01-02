-- Baseline consolidado: el esquema completo del modelo actual (antes V1..V7), para una base nueva.
-- No contiene datos. Generado con pg_dump --schema-only tras aplicar las migraciones originales en orden.

--
-- PostgreSQL database dump
--


-- Dumped from database version 17.12 (Debian 17.12-1.pgdg13+1)
-- Dumped by pg_dump version 17.12 (Debian 17.12-1.pgdg13+1)

SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: reject_onboarding_record_change(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION reject_onboarding_record_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    RAISE EXCEPTION 'Los registros de % no se modifican ni se borran', TG_TABLE_NAME;
END;
$$;


--
-- Name: require_guest_document_action(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION require_guest_document_action() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM guest_document_actions WHERE document_id = OLD.id AND guest_id = OLD.guest_id) THEN
        RAISE EXCEPTION 'Un documento del huésped solo se borra con su evidencia (RN-37)';
    END IF;
    RETURN OLD;
END;
$$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: access_grants; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE access_grants (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    mode character varying(20) NOT NULL,
    token_hash character varying(64) NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    used_at timestamp with time zone,
    revoked_at timestamp with time zone,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    CONSTRAINT ck_access_grants_mode CHECK (((mode)::text = ANY ((ARRAY['LINK'::character varying, 'TEMPORARY_PASSWORD'::character varying])::text[])))
);


--
-- Name: TABLE access_grants; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE access_grants IS 'Accesos del huésped: enlace de activación o contraseña temporal, de un solo uso y 30 minutos (RF-11, RN-32).';


--
-- Name: COLUMN access_grants.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.id IS 'Identificador del acceso (BIGINT de la secuencia access_grants_seq); el BFF no lo muestra.';


--
-- Name: COLUMN access_grants.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.guest_id IS 'Huésped al que pertenece el acceso.';


--
-- Name: COLUMN access_grants.mode; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.mode IS 'LINK (enlace de activación) o TEMPORARY_PASSWORD (contraseña temporal).';


--
-- Name: COLUMN access_grants.token_hash; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.token_hash IS 'SHA-256 en hexadecimal del token del enlace o de la contraseña temporal; el secreto en claro nunca se guarda.';


--
-- Name: COLUMN access_grants.expires_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.expires_at IS 'Vencimiento: 30 minutos después de generarlo (RN-32).';


--
-- Name: COLUMN access_grants.used_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.used_at IS 'Cuándo se usó (enlace activado o contraseña temporal reemplazada, D-30); NULL si no se usó.';


--
-- Name: COLUMN access_grants.revoked_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.revoked_at IS 'Cuándo se revocó al generar otro acceso (RF-17); NULL si no se revocó.';


--
-- Name: COLUMN access_grants.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.created_date IS 'Fecha de creación del registro (auditoría).';


--
-- Name: COLUMN access_grants.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN access_grants.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN access_grants.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN access_grants.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: access_grants_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE access_grants_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: audit_event; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE audit_event (
    id uuid NOT NULL,
    spec_version character varying(8) NOT NULL,
    source character varying(60) NOT NULL,
    type character varying(160) NOT NULL,
    subject character varying(120) NOT NULL,
    occurred_at timestamp with time zone NOT NULL,
    actor_user_id bigint,
    guest_id bigint,
    data jsonb NOT NULL,
    recorded_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ck_audit_event_data CHECK ((jsonb_typeof(data) = 'object'::text)),
    CONSTRAINT ck_audit_event_source CHECK (((source)::text ~ '^/quipu/[a-z]+$'::text)),
    CONSTRAINT ck_audit_event_spec_version CHECK (((spec_version)::text = '1.0'::text)),
    CONSTRAINT ck_audit_event_subject CHECK (((subject)::text ~ '^[a-z-]+/[0-9]+$'::text)),
    CONSTRAINT ck_audit_event_type CHECK (((type)::text ~ '^com\.tarimatwasi\.quipu\.[a-z]+\.[a-z0-9-]+\.v[0-9]+$'::text))
);


--
-- Name: TABLE audit_event; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE audit_event IS 'Traza de auditoría: un hecho confirmado por fila, con forma de CloudEvents 1.0. Solo se inserta (trigger y permisos); un evento entregado dos veces se registra una sola vez.';


--
-- Name: COLUMN audit_event.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.id IS 'CloudEvents id: identificador del evento, único por ocurrencia; clave de idempotencia de la entrega del outbox.';


--
-- Name: COLUMN audit_event.spec_version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.spec_version IS 'CloudEvents specversion: siempre 1.0.';


--
-- Name: COLUMN audit_event.source; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.source IS 'CloudEvents source: /quipu/<módulo> que confirmó el hecho.';


--
-- Name: COLUMN audit_event.type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.type IS 'CloudEvents type: com.tarimatwasi.quipu.<módulo>.<evento>.v<versión del esquema del evento>.';


--
-- Name: COLUMN audit_event.subject; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.subject IS 'CloudEvents subject: <tipo>/<id interno> del recurso del hecho; el id nunca sale sin enmascarar al BFF.';


--
-- Name: COLUMN audit_event.occurred_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.occurred_at IS 'CloudEvents time: cuándo ocurrió el hecho (reloj de la aplicación, dentro de su transacción).';


--
-- Name: COLUMN audit_event.actor_user_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.actor_user_id IS 'Extensión actorid: cuenta que causó el hecho; NULL para el sistema. Sin clave foránea: la traza sobrevive a la cuenta.';


--
-- Name: COLUMN audit_event.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.guest_id IS 'Extensión guestid: huésped al que se refiere el hecho, si lo hay; responde solicitudes ARCO (Ley 29733). Sin clave foránea.';


--
-- Name: COLUMN audit_event.data; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.data IS 'CloudEvents data (application/json): el hecho sin sus metadatos. Solo identificadores y valores, nunca texto libre ni datos personales.';


--
-- Name: COLUMN audit_event.recorded_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN audit_event.recorded_at IS 'Cuándo se escribió la fila (entrega del outbox, después del commit).';


--
-- Name: contracts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE contracts (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    environment_id bigint NOT NULL,
    start_date date NOT NULL,
    end_date date,
    monthly_amount numeric(10,2) NOT NULL,
    payment_day smallint NOT NULL,
    grace_days smallint NOT NULL,
    file_key character varying(255) NOT NULL,
    original_name character varying(255) NOT NULL,
    size_bytes bigint NOT NULL,
    status character varying(20) DEFAULT 'ACTIVE'::character varying NOT NULL,
    version bigint DEFAULT 0 NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    terminated_at timestamp with time zone,
    CONSTRAINT ck_contracts_dates CHECK (((end_date IS NULL) OR (end_date > start_date))),
    CONSTRAINT ck_contracts_grace_days CHECK (((grace_days >= 0) AND (grace_days <= 31))),
    CONSTRAINT ck_contracts_monthly_amount CHECK ((monthly_amount > (0)::numeric)),
    CONSTRAINT ck_contracts_payment_day CHECK (((payment_day >= 1) AND (payment_day <= 31))),
    CONSTRAINT ck_contracts_size_bytes CHECK ((size_bytes > 0)),
    CONSTRAINT ck_contracts_status CHECK (((status)::text = ANY ((ARRAY['ACTIVE'::character varying, 'TERMINATED'::character varying])::text[]))),
    CONSTRAINT ck_contracts_terminated_at CHECK ((((status)::text = 'TERMINATED'::text) = (terminated_at IS NOT NULL)))
);


--
-- Name: TABLE contracts; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE contracts IS 'Contratos de los huéspedes con contrato (RF-03): ambiente, condiciones de pago y PDF. El vencimiento se deriva de end_date; no se borran.';


--
-- Name: COLUMN contracts.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.id IS 'Identificador del contrato (BIGINT de la secuencia contracts_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN contracts.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.guest_id IS 'Huésped con contrato al que pertenece.';


--
-- Name: COLUMN contracts.environment_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.environment_id IS 'Ambiente que ocupa mientras el contrato está vigente (RN-01, RN-20).';


--
-- Name: COLUMN contracts.start_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.start_date IS 'Primer día del contrato, inclusive; puede ser futuro y aun así ocupa el ambiente.';


--
-- Name: COLUMN contracts.end_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.end_date IS 'Último día del contrato, inclusive; NULL es un contrato indefinido (RN-07); es posterior a start_date.';


--
-- Name: COLUMN contracts.monthly_amount; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.monthly_amount IS 'Monto mensual en soles, mayor que 0.';


--
-- Name: COLUMN contracts.payment_day; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.payment_day IS 'Día del mes en que vence el pago, de 1 a 31 (RN-10).';


--
-- Name: COLUMN contracts.grace_days; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.grace_days IS 'Días de gracia después del día de pago, de 0 a 31 (RN-10).';


--
-- Name: COLUMN contracts.file_key; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.file_key IS 'Clave del objeto PDF en el bucket R2; nunca la URL firmada, que se firma al pedir el contrato y caduca.';


--
-- Name: COLUMN contracts.original_name; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.original_name IS 'Nombre del archivo que subió el administrador, saneado.';


--
-- Name: COLUMN contracts.size_bytes; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.size_bytes IS 'Tamaño del PDF en bytes, mayor que 0.';


--
-- Name: COLUMN contracts.status; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.status IS 'ACTIVE o TERMINATED (finalizado a mano, RN-21). Vencido no se guarda: se deriva de end_date.';


--
-- Name: COLUMN contracts.version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.version IS 'Versión para el bloqueo optimista: dos finalizaciones simultáneas no se pisan.';


--
-- Name: COLUMN contracts.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.created_date IS 'Fecha de creación del registro (auditoría).';


--
-- Name: COLUMN contracts.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN contracts.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN contracts.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN contracts.terminated_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN contracts.terminated_at IS 'Instante en que el administrador finalizó el contrato a mano (RN-21); NULL mientras no se finalizó. El último mes que cobra es el de esta fecha en America/Lima.';


--
-- Name: contracts_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE contracts_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: environments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE environments (
    id bigint NOT NULL,
    code character varying(50) NOT NULL,
    type character varying(20) NOT NULL,
    status character varying(20) DEFAULT 'ACTIVE'::character varying NOT NULL,
    version bigint DEFAULT 0 NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    deactivated_at timestamp with time zone,
    CONSTRAINT ck_environments_status CHECK (((status)::text = ANY ((ARRAY['ACTIVE'::character varying, 'INACTIVE'::character varying])::text[]))),
    CONSTRAINT ck_environments_type CHECK (((type)::text = ANY ((ARRAY['ROOM'::character varying, 'CABIN'::character varying])::text[])))
);


--
-- Name: TABLE environments; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE environments IS 'Ambientes alquilables: habitaciones y cabañas (RF-01).';


--
-- Name: COLUMN environments.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.id IS 'Identificador del ambiente (BIGINT de la secuencia environments_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN environments.code; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.code IS 'Código visible del ambiente, por ejemplo "201"; único, sin espacios en los extremos.';


--
-- Name: COLUMN environments.type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.type IS 'ROOM (habitación) o CABIN (cabaña).';


--
-- Name: COLUMN environments.status; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.status IS 'ACTIVE o INACTIVE; un ambiente INACTIVE no aparece en los listados operativos pero conserva su historial (RN-12).';


--
-- Name: COLUMN environments.version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.version IS 'Versión para el bloqueo optimista: dos ediciones simultáneas no se pisan.';


--
-- Name: COLUMN environments.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.created_date IS 'Fecha de creación del registro (auditoría).';


--
-- Name: COLUMN environments.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN environments.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN environments.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN environments.deactivated_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN environments.deactivated_at IS 'Cuándo se desactivó el ambiente (A2.1, TAR-237); nulo mientras está activo.';


--
-- Name: environments_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE environments_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: event_publication; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE event_publication (
    id uuid NOT NULL,
    listener_id text NOT NULL,
    event_type text NOT NULL,
    serialized_event text NOT NULL,
    publication_date timestamp with time zone NOT NULL,
    completion_date timestamp with time zone,
    status text,
    completion_attempts integer,
    last_resubmission_date timestamp with time zone
);


--
-- Name: TABLE event_publication; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE event_publication IS 'Outbox de eventos de dominio (Spring Modulith): una fila por evento y listener persistente; se escribe en la transacción del caso de uso y se borra cuando el listener termina (completion-mode delete).';


--
-- Name: COLUMN event_publication.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN event_publication.id IS 'Identificador de la publicación (uno por evento y listener).';


--
-- Name: COLUMN event_publication.listener_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN event_publication.listener_id IS 'Método del listener que debe consumir el evento (clase.método(tipo)); renombrarlo deja huérfanas sus publicaciones pendientes.';


--
-- Name: COLUMN event_publication.event_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN event_publication.event_type IS 'Clase del evento de dominio; renombrarla impide leer sus publicaciones pendientes.';


--
-- Name: COLUMN event_publication.serialized_event; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN event_publication.serialized_event IS 'El evento en JSON (Jackson): solo identificadores y valores, nunca datos personales (QP-EVT-02).';


--
-- Name: COLUMN event_publication.publication_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN event_publication.publication_date IS 'Cuándo se publicó el evento (dentro de la transacción del caso de uso).';


--
-- Name: COLUMN event_publication.completion_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN event_publication.completion_date IS 'Cuándo terminó el listener; NULL mientras está pendiente o falló.';


--
-- Name: COLUMN event_publication.status; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN event_publication.status IS 'Estado de Modulith: PUBLISHED, PROCESSING, COMPLETED, FAILED o RESUBMITTED.';


--
-- Name: COLUMN event_publication.completion_attempts; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN event_publication.completion_attempts IS 'Intentos de entrega al listener.';


--
-- Name: COLUMN event_publication.last_resubmission_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN event_publication.last_resubmission_date IS 'Último reenvío de una publicación fallida; NULL si nunca se reenvió.';


--
-- Name: expenses; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE expenses (
    id bigint NOT NULL,
    type character varying(20) NOT NULL,
    environment_id bigint,
    amount numeric(10,2) NOT NULL,
    month date NOT NULL,
    description text,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    version bigint DEFAULT 0 NOT NULL,
    CONSTRAINT ck_expenses_amount CHECK ((amount > (0)::numeric)),
    CONSTRAINT ck_expenses_month CHECK ((month = (date_trunc('month'::text, (month)::timestamp with time zone))::date)),
    CONSTRAINT ck_expenses_type CHECK (((type)::text = ANY ((ARRAY['UTILITIES'::character varying, 'MAINTENANCE'::character varying, 'CLEANING_SUPPLIES'::character varying, 'TAXES_FEES'::character varying])::text[])))
);


--
-- Name: TABLE expenses; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE expenses IS 'Egresos operativos del negocio, en conjunto y sin reparto entre integrantes (RF-07, RN-11); se editan con bloqueo optimista y se eliminan libremente (RN-24).';


--
-- Name: COLUMN expenses.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.id IS 'Identificador del egreso (BIGINT de la secuencia expenses_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN expenses.type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.type IS 'Categoría: UTILITIES (luz, agua, internet), MAINTENANCE (mantenimiento y reparaciones), CLEANING_SUPPLIES (limpieza e insumos) o TAXES_FEES (impuestos y tasas).';


--
-- Name: COLUMN expenses.environment_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.environment_id IS 'Ambiente al que se atribuye el gasto; opcional y aún sin uso (el contrato de RF-07 no lo pide).';


--
-- Name: COLUMN expenses.amount; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.amount IS 'Monto en soles, mayor que 0.';


--
-- Name: COLUMN expenses.month; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.month IS 'Mes al que pertenece el egreso, truncado al primer día del mes.';


--
-- Name: COLUMN expenses.description; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.description IS 'Descripción opcional.';


--
-- Name: COLUMN expenses.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.created_date IS 'Fecha de creación del registro (auditoría).';


--
-- Name: COLUMN expenses.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN expenses.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN expenses.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN expenses.version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN expenses.version IS 'Versión para el bloqueo optimista: dos ediciones simultáneas no se pisan.';


--
-- Name: expenses_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE expenses_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: fines; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE fines (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    amount numeric(10,2) NOT NULL,
    month date NOT NULL,
    description text,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    CONSTRAINT ck_fines_amount CHECK ((amount > (0)::numeric)),
    CONSTRAINT ck_fines_description CHECK ((char_length(description) <= 500)),
    CONSTRAINT ck_fines_month CHECK ((month = (date_trunc('month'::text, (month)::timestamp with time zone))::date))
);


--
-- Name: TABLE fines; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE fines IS 'Multas cobradas a un huésped, ingreso directo de su mes (RF-19, RN-30); no se editan y se eliminan libremente (RN-24).';


--
-- Name: COLUMN fines.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN fines.id IS 'Identificador de la multa (BIGINT de la secuencia fines_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN fines.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN fines.guest_id IS 'Huésped al que se cobra la multa, activo o inactivo.';


--
-- Name: COLUMN fines.amount; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN fines.amount IS 'Monto en soles, mayor que 0.';


--
-- Name: COLUMN fines.month; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN fines.month IS 'Mes en que la multa cuenta como ingreso, truncado al primer día del mes.';


--
-- Name: COLUMN fines.description; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN fines.description IS 'Descripción opcional, de hasta 500 caracteres.';


--
-- Name: COLUMN fines.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN fines.created_date IS 'Fecha de creación del registro (auditoría).';


--
-- Name: COLUMN fines.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN fines.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN fines.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN fines.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN fines.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN fines.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: fines_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE fines_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: guest_consents; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE guest_consents (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    consent_version character varying(50) NOT NULL,
    accepted_at timestamp with time zone NOT NULL,
    text_sha256 character varying(64) NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    CONSTRAINT ck_guest_consents_text_sha256 CHECK (((text_sha256)::text ~ '^[0-9a-f]{64}$'::text))
);


--
-- Name: TABLE guest_consents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE guest_consents IS 'Consentimientos de tratamiento de datos personales que aceptó el huésped (RF-14, RN-14). No se modifican ni se borran.';


--
-- Name: COLUMN guest_consents.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_consents.id IS 'Identificador del consentimiento (BIGINT de la secuencia guest_consents_seq); el BFF no lo muestra.';


--
-- Name: COLUMN guest_consents.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_consents.guest_id IS 'Huésped que aceptó.';


--
-- Name: COLUMN guest_consents.consent_version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_consents.consent_version IS 'Versión del texto aceptado, la vigente en la configuración del backend al aceptar.';


--
-- Name: COLUMN guest_consents.accepted_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_consents.accepted_at IS 'Fecha y hora en que el huésped aceptó (RN-14).';


--
-- Name: COLUMN guest_consents.text_sha256; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_consents.text_sha256 IS 'SHA-256 en hexadecimal del texto aceptado, para probar qué texto exacto se mostró.';


--
-- Name: COLUMN guest_consents.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_consents.created_date IS 'Fecha de creación del registro (auditoría).';


--
-- Name: COLUMN guest_consents.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_consents.last_modified_date IS 'Fecha de la última modificación del registro (auditoría); igual a la de creación, el registro no cambia.';


--
-- Name: COLUMN guest_consents.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_consents.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN guest_consents.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_consents.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: guest_consents_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE guest_consents_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: guest_document_actions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE guest_document_actions (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    document_id bigint NOT NULL,
    replacement_document_id bigint,
    action character varying(20) NOT NULL,
    reason character varying(20) NOT NULL,
    requested_at date,
    request_channel character varying(20),
    note character varying(500),
    content_type character varying(100) NOT NULL,
    size_bytes bigint NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint NOT NULL,
    last_modified_by_id bigint,
    CONSTRAINT ck_guest_document_actions_action CHECK (((action)::text = ANY ((ARRAY['DELETE'::character varying, 'REPLACE'::character varying])::text[]))),
    CONSTRAINT ck_guest_document_actions_channel CHECK (((request_channel)::text = ANY ((ARRAY['WHATSAPP'::character varying, 'EMAIL'::character varying, 'IN_PERSON'::character varying, 'OTHER'::character varying])::text[]))),
    CONSTRAINT ck_guest_document_actions_content_type CHECK (((content_type)::text = ANY ((ARRAY['image/jpeg'::character varying, 'image/png'::character varying, 'application/pdf'::character varying])::text[]))),
    CONSTRAINT ck_guest_document_actions_note CHECK (((note IS NULL) OR (btrim((note)::text) <> ''::text))),
    CONSTRAINT ck_guest_document_actions_reason CHECK (((((reason)::text = 'ARCO_REQUEST'::text) AND (requested_at IS NOT NULL) AND (request_channel IS NOT NULL)) OR (((reason)::text = 'UPLOAD_ERROR'::text) AND (requested_at IS NULL) AND (request_channel IS NULL)))),
    CONSTRAINT ck_guest_document_actions_replacement CHECK ((((action)::text = 'REPLACE'::text) = (replacement_document_id IS NOT NULL))),
    CONSTRAINT ck_guest_document_actions_size_bytes CHECK (((size_bytes > 0) AND (size_bytes <= 5242880)))
);


--
-- Name: TABLE guest_document_actions; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE guest_document_actions IS 'Evidencia de cada borrado o reemplazo de un documento del huésped por el administrador (RN-37): quién, cuándo y por qué. Solo se inserta; nunca guarda el nombre, la clave ni el contenido del archivo.';


--
-- Name: COLUMN guest_document_actions.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.id IS 'Identificador de la acción (BIGINT de la secuencia guest_document_actions_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN guest_document_actions.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.guest_id IS 'Huésped dueño del documento.';


--
-- Name: COLUMN guest_document_actions.document_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.document_id IS 'Documento borrado o reemplazado; sin clave foránea, porque la fila del documento ya no existe.';


--
-- Name: COLUMN guest_document_actions.replacement_document_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.replacement_document_id IS 'Documento nuevo de un reemplazo (REPLACE); NULL en un borrado. Sin clave foránea: el nuevo también puede borrarse después.';


--
-- Name: COLUMN guest_document_actions.action; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.action IS 'DELETE (borrado) o REPLACE (reemplazo).';


--
-- Name: COLUMN guest_document_actions.reason; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.reason IS 'ARCO_REQUEST (solicitud ARCO del titular) o UPLOAD_ERROR (error de carga).';


--
-- Name: COLUMN guest_document_actions.requested_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.requested_at IS 'Fecha en que el titular hizo la solicitud ARCO (America/Lima); obligatoria con ARCO_REQUEST, NULL con UPLOAD_ERROR.';


--
-- Name: COLUMN guest_document_actions.request_channel; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.request_channel IS 'Canal de la solicitud ARCO (WHATSAPP, EMAIL, IN_PERSON u OTHER); obligatorio con ARCO_REQUEST, NULL con UPLOAD_ERROR.';


--
-- Name: COLUMN guest_document_actions.note; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.note IS 'Referencia opcional (ticket o canal), sin datos personales del titular; NULL si no hay. Nunca se registra en logs.';


--
-- Name: COLUMN guest_document_actions.content_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.content_type IS 'Tipo del archivo borrado o reemplazado (image/jpeg, image/png o application/pdf).';


--
-- Name: COLUMN guest_document_actions.size_bytes; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.size_bytes IS 'Tamaño en bytes del archivo borrado o reemplazado.';


--
-- Name: COLUMN guest_document_actions.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.created_date IS 'Fecha y hora de la acción (auditoría); en un borrado, cuándo lo pidió el administrador.';


--
-- Name: COLUMN guest_document_actions.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.last_modified_date IS 'Fecha de la última modificación del registro (auditoría); igual a la de creación, el registro no cambia.';


--
-- Name: COLUMN guest_document_actions.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.created_by_id IS 'Administrador que hizo la acción (actor, auditoría); obligatorio.';


--
-- Name: COLUMN guest_document_actions.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_actions.last_modified_by_id IS 'Usuario que modificó el registro por última vez (auditoría); igual al actor, el registro no cambia.';


--
-- Name: guest_document_actions_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE guest_document_actions_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: guest_document_deletions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE guest_document_deletions (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    document_id bigint NOT NULL,
    reason character varying(20) NOT NULL,
    requested_at date,
    request_channel character varying(20),
    note character varying(500),
    content_type character varying(100) NOT NULL,
    size_bytes bigint NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint NOT NULL,
    last_modified_by_id bigint,
    CONSTRAINT ck_guest_document_deletions_channel CHECK (((request_channel)::text = ANY ((ARRAY['WHATSAPP'::character varying, 'EMAIL'::character varying, 'IN_PERSON'::character varying, 'OTHER'::character varying])::text[]))),
    CONSTRAINT ck_guest_document_deletions_content_type CHECK (((content_type)::text = ANY ((ARRAY['image/jpeg'::character varying, 'image/png'::character varying, 'application/pdf'::character varying])::text[]))),
    CONSTRAINT ck_guest_document_deletions_note CHECK (((note IS NULL) OR (btrim((note)::text) <> ''::text))),
    CONSTRAINT ck_guest_document_deletions_reason CHECK (((((reason)::text = 'ARCO_REQUEST'::text) AND (requested_at IS NOT NULL) AND (request_channel IS NOT NULL)) OR (((reason)::text = 'UPLOAD_ERROR'::text) AND (requested_at IS NULL) AND (request_channel IS NULL)))),
    CONSTRAINT ck_guest_document_deletions_size_bytes CHECK (((size_bytes > 0) AND (size_bytes <= 5242880)))
);


--
-- Name: TABLE guest_document_deletions; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE guest_document_deletions IS 'Borrados de documentos del huésped en curso (RN-37): la intención se guarda antes de borrar el objeto de R2 y se consolida en guest_document_actions cuando la fila del documento se borra; si queda, la aplicación termina el borrado. Nunca guarda el nombre, la clave ni el contenido del archivo.';


--
-- Name: COLUMN guest_document_deletions.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.id IS 'Identificador de la intención (BIGINT de la secuencia guest_document_deletions_seq); interno, el BFF no lo muestra.';


--
-- Name: COLUMN guest_document_deletions.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.guest_id IS 'Huésped dueño del documento; sin clave foránea (ver la migración).';


--
-- Name: COLUMN guest_document_deletions.document_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.document_id IS 'Documento que se borra; uno por documento.';


--
-- Name: COLUMN guest_document_deletions.reason; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.reason IS 'ARCO_REQUEST (solicitud ARCO del titular) o UPLOAD_ERROR (error de carga).';


--
-- Name: COLUMN guest_document_deletions.requested_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.requested_at IS 'Fecha de la solicitud ARCO (America/Lima); obligatoria con ARCO_REQUEST, NULL con UPLOAD_ERROR.';


--
-- Name: COLUMN guest_document_deletions.request_channel; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.request_channel IS 'Canal de la solicitud ARCO; obligatorio con ARCO_REQUEST, NULL con UPLOAD_ERROR.';


--
-- Name: COLUMN guest_document_deletions.note; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.note IS 'Referencia opcional (ticket o canal), sin datos personales; nunca se registra en logs.';


--
-- Name: COLUMN guest_document_deletions.content_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.content_type IS 'Tipo del archivo que se borra.';


--
-- Name: COLUMN guest_document_deletions.size_bytes; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.size_bytes IS 'Tamaño en bytes del archivo que se borra.';


--
-- Name: COLUMN guest_document_deletions.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.created_date IS 'Cuándo pidió el administrador el borrado; es la fecha de la evidencia.';


--
-- Name: COLUMN guest_document_deletions.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.last_modified_date IS 'Fecha de la última modificación del registro; igual a la de creación.';


--
-- Name: COLUMN guest_document_deletions.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.created_by_id IS 'Administrador que pidió el borrado (actor de la evidencia); obligatorio.';


--
-- Name: COLUMN guest_document_deletions.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_deletions.last_modified_by_id IS 'Usuario que modificó el registro por última vez; igual al actor.';


--
-- Name: guest_document_deletions_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE guest_document_deletions_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: guest_document_purges; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE guest_document_purges (
    id bigint NOT NULL,
    storage_key character varying(255) NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint
);


--
-- Name: TABLE guest_document_purges; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE guest_document_purges IS 'Objetos de R2 de documentos del huésped que ya no tienen fila (el archivo antiguo de un reemplazo, RN-37) y falta borrar del bucket; la aplicación los reintenta hasta lograrlo y entonces borra la fila.';


--
-- Name: COLUMN guest_document_purges.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_purges.id IS 'Identificador del pendiente (BIGINT de la secuencia guest_document_purges_seq); interno, el BFF no lo muestra.';


--
-- Name: COLUMN guest_document_purges.storage_key; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_purges.storage_key IS 'Clave aleatoria del objeto en el bucket R2, bajo guest-documents/; nunca la URL firmada. Nunca se registra en logs.';


--
-- Name: COLUMN guest_document_purges.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_purges.created_date IS 'Fecha de creación del registro (auditoría): cuándo quedó pendiente el borrado.';


--
-- Name: COLUMN guest_document_purges.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_purges.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN guest_document_purges.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_purges.created_by_id IS 'Usuario con sesión que dejó pendiente el borrado (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN guest_document_purges.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_document_purges.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: guest_document_purges_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE guest_document_purges_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: guest_documents; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE guest_documents (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    storage_key character varying(255) NOT NULL,
    original_name character varying(255) NOT NULL,
    content_type character varying(100) NOT NULL,
    size_bytes bigint NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    CONSTRAINT ck_guest_documents_content_type CHECK (((content_type)::text = ANY ((ARRAY['image/jpeg'::character varying, 'image/png'::character varying, 'application/pdf'::character varying])::text[]))),
    CONSTRAINT ck_guest_documents_size_bytes CHECK (((size_bytes > 0) AND (size_bytes <= 5242880)))
);


--
-- Name: TABLE guest_documents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE guest_documents IS 'Documentos que el huésped sube en su onboarding (RN-37): a lo sumo 5, solo los ve el administrador. No se modifican ni se borran.';


--
-- Name: COLUMN guest_documents.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.id IS 'Identificador del documento (BIGINT de la secuencia guest_documents_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN guest_documents.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.guest_id IS 'Huésped que subió el documento.';


--
-- Name: COLUMN guest_documents.storage_key; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.storage_key IS 'Clave aleatoria del objeto en el bucket R2, bajo guest-documents/; nunca la URL firmada.';


--
-- Name: COLUMN guest_documents.original_name; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.original_name IS 'Nombre del archivo que subió el huésped, saneado.';


--
-- Name: COLUMN guest_documents.content_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.content_type IS 'Tipo del archivo (image/jpeg, image/png o application/pdf), deducido del contenido y nunca del que declara el cliente.';


--
-- Name: COLUMN guest_documents.size_bytes; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.size_bytes IS 'Tamaño del archivo en bytes, entre 1 y 5 MB (RF-15).';


--
-- Name: COLUMN guest_documents.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.created_date IS 'Fecha de creación del registro (auditoría); es cuándo se subió el documento.';


--
-- Name: COLUMN guest_documents.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.last_modified_date IS 'Fecha de la última modificación del registro (auditoría); igual a la de creación, el registro no cambia.';


--
-- Name: COLUMN guest_documents.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN guest_documents.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_documents.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: guest_documents_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE guest_documents_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: guest_email_verifications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE guest_email_verifications (
    guest_id bigint NOT NULL,
    email character varying(200) NOT NULL,
    code_hash character varying(255) NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    last_sent_at timestamp with time zone NOT NULL,
    attempts smallint DEFAULT 0 NOT NULL,
    CONSTRAINT ck_guest_email_verification_attempts CHECK (((attempts >= 0) AND (attempts <= 5)))
);


--
-- Name: TABLE guest_email_verifications; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE guest_email_verifications IS 'Solicitud pendiente de confirmar el correo del huésped; el correo vigente no cambia hasta validar el código (TAR-349).';


--
-- Name: COLUMN guest_email_verifications.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_email_verifications.guest_id IS 'Huésped que pidió el cambio; a lo sumo una solicitud pendiente por huésped.';


--
-- Name: COLUMN guest_email_verifications.email; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_email_verifications.email IS 'Correo nuevo que espera su código; pasa a ser el correo de la cuenta al confirmarlo.';


--
-- Name: COLUMN guest_email_verifications.code_hash; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_email_verifications.code_hash IS 'Hash del código de 6 dígitos enviado al correo nuevo; el código nunca se guarda en claro.';


--
-- Name: COLUMN guest_email_verifications.expires_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_email_verifications.expires_at IS 'Instante en que el código deja de servir (10 minutos después del envío).';


--
-- Name: COLUMN guest_email_verifications.last_sent_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_email_verifications.last_sent_at IS 'Último envío de un código; otro envío espera 60 segundos desde aquí.';


--
-- Name: COLUMN guest_email_verifications.attempts; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guest_email_verifications.attempts IS 'Códigos equivocados ingresados; con 5 la solicitud vence y hay que pedir otro código.';


--
-- Name: guests; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE guests (
    id bigint NOT NULL,
    full_name character varying(200),
    document_type character varying(20) NOT NULL,
    document_number character varying(20) NOT NULL,
    phone character varying(30),
    guest_type character varying(20) NOT NULL,
    current_environment_id bigint,
    emergency_contact_name character varying(200),
    emergency_contact_relationship character varying(50),
    emergency_contact_phone character varying(30),
    status character varying(20) DEFAULT 'PENDING_ACTIVATION'::character varying NOT NULL,
    status_before_inactive character varying(20),
    personal_data_completed_at timestamp with time zone,
    documents_step_completed_at timestamp with time zone,
    version bigint DEFAULT 0 NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    CONSTRAINT ck_guests_document_type CHECK (((document_type)::text = ANY ((ARRAY['DNI'::character varying, 'CE'::character varying, 'PASSPORT'::character varying])::text[]))),
    CONSTRAINT ck_guests_status CHECK (((status)::text = ANY ((ARRAY['PENDING_ACTIVATION'::character varying, 'ONBOARDING'::character varying, 'ACTIVE'::character varying, 'INACTIVE'::character varying])::text[]))),
    CONSTRAINT ck_guests_status_before_inactive CHECK (((status_before_inactive IS NULL) OR ((status_before_inactive)::text = ANY ((ARRAY['PENDING_ACTIVATION'::character varying, 'ONBOARDING'::character varying, 'ACTIVE'::character varying])::text[])))),
    CONSTRAINT ck_guests_type CHECK (((guest_type)::text = ANY ((ARRAY['CONTRACT'::character varying, 'TEMPORARY'::character varying])::text[])))
);


--
-- Name: TABLE guests; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE guests IS 'Huéspedes con contrato y temporales (RF-02). Se desactivan, nunca se borran (RN-12).';


--
-- Name: COLUMN guests.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.id IS 'Identificador del huésped (BIGINT de la secuencia guests_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN guests.full_name; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.full_name IS 'Nombre completo; NULL hasta que el huésped completa sus datos personales en el onboarding (RN-33).';


--
-- Name: COLUMN guests.document_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.document_type IS 'DNI, CE o PASSPORT; con document_number es la clave de la persona (RN-18).';


--
-- Name: COLUMN guests.document_number; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.document_number IS 'Número de documento; único junto con document_type (RN-18).';


--
-- Name: COLUMN guests.phone; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.phone IS 'Teléfono de contacto; el administrador puede darlo al registrar y el huésped lo completa en el onboarding (RN-31, RN-33).';


--
-- Name: COLUMN guests.guest_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.guest_type IS 'CONTRACT (con contrato) o TEMPORARY (estadía corta).';


--
-- Name: COLUMN guests.current_environment_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.current_environment_id IS 'Ambiente que ocupa hoy, si lo hay.';


--
-- Name: COLUMN guests.emergency_contact_name; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.emergency_contact_name IS 'Nombre del contacto de emergencia, opcional (RN-29).';


--
-- Name: COLUMN guests.emergency_contact_relationship; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.emergency_contact_relationship IS 'Parentesco del contacto de emergencia, opcional (RN-29).';


--
-- Name: COLUMN guests.emergency_contact_phone; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.emergency_contact_phone IS 'Celular del contacto de emergencia, opcional (RN-29).';


--
-- Name: COLUMN guests.status; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.status IS 'PENDING_ACTIVATION, ONBOARDING, ACTIVE o INACTIVE (RN-36).';


--
-- Name: COLUMN guests.status_before_inactive; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.status_before_inactive IS 'Estado que tenía al desactivarlo, para restaurarlo al reactivar (CU-28); NULL si no está inactivo.';


--
-- Name: COLUMN guests.personal_data_completed_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.personal_data_completed_at IS 'Cuándo el huésped completó el paso de datos personales (RN-33); NULL si aún no.';


--
-- Name: COLUMN guests.documents_step_completed_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.documents_step_completed_at IS 'Cuándo el huésped subió o saltó el paso de documentos (RN-37); NULL si aún no.';


--
-- Name: COLUMN guests.version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.version IS 'Versión para el bloqueo optimista: dos ediciones simultáneas no se pisan.';


--
-- Name: COLUMN guests.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.created_date IS 'Fecha de creación del registro (auditoría).';


--
-- Name: COLUMN guests.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN guests.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN guests.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN guests.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: guests_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE guests_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: notification_reads; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE notification_reads (
    notification_id bigint NOT NULL,
    user_id bigint NOT NULL,
    read_at timestamp with time zone NOT NULL
);


--
-- Name: TABLE notification_reads; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE notification_reads IS 'Quién leyó qué notificación y cuándo: cada administrador tiene su propio estado en la bandeja compartida.';


--
-- Name: COLUMN notification_reads.notification_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notification_reads.notification_id IS 'Notificación leída; se borra con ella.';


--
-- Name: COLUMN notification_reads.user_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notification_reads.user_id IS 'Cuenta que la leyó. Sin clave foránea: el estado de lectura no bloquea la cuenta.';


--
-- Name: COLUMN notification_reads.read_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notification_reads.read_at IS 'La primera vez que la cuenta la leyó; marcarla otra vez no la cambia.';


--
-- Name: notifications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE notifications (
    id bigint NOT NULL,
    event_id uuid NOT NULL,
    type character varying(40) NOT NULL,
    audience character varying(20) NOT NULL,
    guest_id bigint,
    target_kind character varying(20) NOT NULL,
    target_id bigint NOT NULL,
    facts jsonb NOT NULL,
    created_at timestamp with time zone NOT NULL,
    CONSTRAINT ck_notifications_audience CHECK (((audience)::text = ANY ((ARRAY['ADMINISTRATORS'::character varying, 'GUEST'::character varying])::text[]))),
    CONSTRAINT ck_notifications_facts CHECK ((jsonb_typeof(facts) = 'object'::text)),
    CONSTRAINT ck_notifications_guest CHECK ((((audience)::text <> 'GUEST'::text) OR (guest_id IS NOT NULL))),
    CONSTRAINT ck_notifications_target_kind CHECK (((target_kind)::text = ANY ((ARRAY['PAYMENT'::character varying, 'GUEST'::character varying, 'CONTRACT'::character varying, 'FINE'::character varying, 'REFUND'::character varying, 'DOCUMENT'::character varying])::text[]))),
    CONSTRAINT ck_notifications_type CHECK (((type)::text = ANY ((ARRAY['PAYMENT_PROOF_SUBMITTED'::character varying, 'ONBOARDING_COMPLETED'::character varying, 'GUEST_DOCUMENT_UPLOADED'::character varying, 'CONTRACT_EXPIRING'::character varying, 'PAYMENT_OVERDUE'::character varying, 'STAY_ENDING'::character varying, 'ACCESS_EXPIRED'::character varying, 'PAYMENT_APPROVED'::character varying, 'PAYMENT_REJECTED'::character varying, 'REFUND_CREATED'::character varying, 'FINE_APPLIED'::character varying, 'CONTRACT_SIGNED'::character varying, 'CONTRACT_TERMINATED'::character varying, 'PAYMENT_DUE'::character varying])::text[])))
);


--
-- Name: TABLE notifications; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE notifications IS 'Notificaciones de campana: una por evento de dominio y tipo. Solo hechos; el texto se arma al leer. Se borran a los 90 días, de a pocas mientras llegan nuevas.';


--
-- Name: COLUMN notifications.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notifications.id IS 'Identificador (identidad); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN notifications.event_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notifications.event_id IS 'Evento de dominio que la generó (id de CloudEvents en audit_event); con el tipo, clave de idempotencia de la entrega del outbox.';


--
-- Name: COLUMN notifications.type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notifications.type IS 'Qué pasó (NotificationType del contrato); fija la audiencia y el texto.';


--
-- Name: COLUMN notifications.audience; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notifications.audience IS 'ADMINISTRATORS (bandeja compartida, lectura por cuenta) o GUEST (la del huésped guest_id).';


--
-- Name: COLUMN notifications.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notifications.guest_id IS 'Huésped al que va (GUEST) o del que trata (ADMINISTRATORS, si aplica). Sin clave foránea: la notificación no bloquea al huésped.';


--
-- Name: COLUMN notifications.target_kind; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notifications.target_kind IS 'Tipo del recurso que abre (PAYMENT, GUEST, CONTRACT, FINE, REFUND o DOCUMENT).';


--
-- Name: COLUMN notifications.target_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notifications.target_id IS 'Id interno del recurso que abre; el BFF lo enmascara para la sesión.';


--
-- Name: COLUMN notifications.facts; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notifications.facts IS 'Valores que el texto necesita (montos, meses, fechas) por nombre; nunca texto libre ni datos personales.';


--
-- Name: COLUMN notifications.created_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN notifications.created_at IS 'Cuándo ocurrió el hecho (el del evento, no el de la entrega).';


--
-- Name: notifications_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE notifications ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME notifications_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: passkey_ceremony; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE passkey_ceremony (
    id uuid NOT NULL,
    purpose character varying(8) NOT NULL,
    binding_hash character(64) NOT NULL,
    options jsonb NOT NULL,
    expires_at timestamp with time zone NOT NULL,
    user_id bigint,
    security_version bigint,
    name character varying(80),
    CONSTRAINT passkey_ceremony_check CHECK (((((purpose)::text = 'LOGIN'::text) AND (user_id IS NULL) AND (security_version IS NULL) AND (name IS NULL)) OR (((purpose)::text = 'REGISTER'::text) AND (user_id IS NOT NULL) AND (security_version IS NOT NULL) AND (name IS NOT NULL))))
);


--
-- Name: TABLE passkey_ceremony; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE passkey_ceremony IS 'Desafíos WebAuthn vigentes hasta su consumo o purga.';


--
-- Name: COLUMN passkey_ceremony.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_ceremony.id IS 'Identificador aleatorio entregado al navegador para completar el desafío.';


--
-- Name: COLUMN passkey_ceremony.purpose; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_ceremony.purpose IS 'Operación autorizada, alta o inicio de sesión.';


--
-- Name: COLUMN passkey_ceremony.binding_hash; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_ceremony.binding_hash IS 'SHA-256 del valor aleatorio de la cookie temporal o del identificador de sesión.';


--
-- Name: COLUMN passkey_ceremony.options; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_ceremony.options IS 'Opciones WebAuthn que contienen el desafío y se comprueban al recibir la prueba.';


--
-- Name: COLUMN passkey_ceremony.expires_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_ceremony.expires_at IS 'Instante en que vence el desafío.';


--
-- Name: COLUMN passkey_ceremony.user_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_ceremony.user_id IS 'Cuenta cuya contraseña autorizó el alta. Nulo para el acceso.';


--
-- Name: COLUMN passkey_ceremony.security_version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_ceremony.security_version IS 'Versión de seguridad de la cuenta al autorizar el alta. Nula para el acceso.';


--
-- Name: COLUMN passkey_ceremony.name; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_ceremony.name IS 'Nombre de la credencial autorizada. Nulo para el acceso.';


--
-- Name: passkey_credential; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE passkey_credential (
    id uuid NOT NULL,
    credential_id character varying(1364) NOT NULL,
    user_id bigint NOT NULL,
    public_key bytea NOT NULL,
    attestation bytea NOT NULL,
    signature_count bigint NOT NULL,
    backup_eligible boolean NOT NULL,
    backup_state boolean NOT NULL,
    transports character varying(150) NOT NULL,
    name character varying(80) NOT NULL,
    created_at timestamp with time zone NOT NULL,
    last_used_at timestamp with time zone,
    revoked_at timestamp with time zone,
    CONSTRAINT passkey_credential_signature_count_check CHECK (((signature_count >= 0) AND (signature_count <= '4294967295'::bigint)))
);


--
-- Name: TABLE passkey_credential; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE passkey_credential IS 'Credenciales WebAuthn registradas y su historial de revocación.';


--
-- Name: COLUMN passkey_credential.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.id IS 'Identificador opaco que el BFF expone para gestionar la passkey.';


--
-- Name: COLUMN passkey_credential.credential_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.credential_id IS 'Identificador WebAuthn del autenticador, en base64url.';


--
-- Name: COLUMN passkey_credential.user_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.user_id IS 'Cuenta propietaria de la passkey.';


--
-- Name: COLUMN passkey_credential.public_key; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.public_key IS 'Clave pública COSE verificada en el registro.';


--
-- Name: COLUMN passkey_credential.attestation; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.attestation IS 'Objeto CBOR de registro que necesita el verificador de Spring Security.';


--
-- Name: COLUMN passkey_credential.signature_count; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.signature_count IS 'Contador de firmas observado en la última prueba válida.';


--
-- Name: COLUMN passkey_credential.backup_eligible; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.backup_eligible IS 'Indicador WebAuthn de si la passkey admite copias de seguridad.';


--
-- Name: COLUMN passkey_credential.backup_state; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.backup_state IS 'Último estado de respaldo verificado de la passkey.';


--
-- Name: COLUMN passkey_credential.transports; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.transports IS 'Transportes WebAuthn admitidos, separados por comas.';


--
-- Name: COLUMN passkey_credential.name; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.name IS 'Nombre de la passkey elegido por su propietario.';


--
-- Name: COLUMN passkey_credential.created_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.created_at IS 'Instante en que se registró la passkey.';


--
-- Name: COLUMN passkey_credential.last_used_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.last_used_at IS 'Instante del último acceso válido, nulo antes del primer uso.';


--
-- Name: COLUMN passkey_credential.revoked_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_credential.revoked_at IS 'Instante de revocación lógica, nulo mientras la credencial siga activa.';


--
-- Name: passkey_user; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE passkey_user (
    user_id bigint NOT NULL,
    user_handle character varying(43) NOT NULL
);


--
-- Name: TABLE passkey_user; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE passkey_user IS 'Identidad opaca de WebAuthn que se crea en el primer registro correcto.';


--
-- Name: COLUMN passkey_user.user_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_user.user_id IS 'Cuenta propietaria de la identidad WebAuthn.';


--
-- Name: COLUMN passkey_user.user_handle; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN passkey_user.user_handle IS 'Identificador aleatorio y estable de la cuenta, en base64url.';


--
-- Name: payment_proofs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE payment_proofs (
    id bigint NOT NULL,
    payment_id bigint NOT NULL,
    kind character varying(10) NOT NULL,
    declared_amount numeric(10,2) NOT NULL,
    verified_amount numeric(10,2),
    method character varying(50),
    file_key character varying(255),
    original_name character varying(255),
    content_type character varying(100),
    size_bytes bigint,
    uploaded_by character varying(20) NOT NULL,
    received_on date,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    CONSTRAINT ck_payment_proofs_declared_amount CHECK ((declared_amount > (0)::numeric)),
    CONSTRAINT ck_payment_proofs_file CHECK (((((kind)::text = 'VOUCHER'::text) AND (file_key IS NOT NULL) AND (original_name IS NOT NULL) AND ((content_type)::text = ANY ((ARRAY['image/jpeg'::character varying, 'image/png'::character varying, 'application/pdf'::character varying])::text[])) AND (size_bytes > 0)) OR (((kind)::text = 'CASH'::text) AND (file_key IS NULL) AND (original_name IS NULL) AND (content_type IS NULL) AND (size_bytes IS NULL)))),
    CONSTRAINT ck_payment_proofs_kind CHECK (((kind)::text = ANY ((ARRAY['VOUCHER'::character varying, 'CASH'::character varying])::text[]))),
    CONSTRAINT ck_payment_proofs_uploaded_by CHECK (((uploaded_by)::text = ANY ((ARRAY['GUEST'::character varying, 'ADMIN'::character varying])::text[]))),
    CONSTRAINT ck_payment_proofs_verified_amount CHECK (((verified_amount IS NULL) OR (verified_amount >= (0)::numeric)))
);


--
-- Name: TABLE payment_proofs; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE payment_proofs IS 'Comprobantes de un pago (RN-22, TAR-239): de 1 a 5 por pago, voucher (archivo) o efectivo sin voucher, con el monto declarado y el verificado al aprobar (RN-16).';


--
-- Name: COLUMN payment_proofs.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.id IS 'Identificador del comprobante (BIGINT de la secuencia payment_proofs_seq); el BFF lo muestra enmascarado.';


--
-- Name: COLUMN payment_proofs.payment_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.payment_id IS 'Pago al que pertenece el comprobante.';


--
-- Name: COLUMN payment_proofs.kind; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.kind IS 'VOUCHER (imagen o PDF, RF-15) o CASH (efectivo sin voucher, RN-22).';


--
-- Name: COLUMN payment_proofs.declared_amount; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.declared_amount IS 'Monto declarado del comprobante, en soles (RN-16).';


--
-- Name: COLUMN payment_proofs.verified_amount; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.verified_amount IS 'Monto que verificó el administrador al aprobar el pago (RN-16); nulo mientras el pago no está aprobado; 0 si el comprobante no valía.';


--
-- Name: COLUMN payment_proofs.method; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.method IS 'Medio de pago en texto libre (RN-28), por ejemplo Yape o transferencia; nulo si no se dijo.';


--
-- Name: COLUMN payment_proofs.file_key; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.file_key IS 'Clave del voucher en R2 (RN-22); nula para el efectivo. Nunca se muestra: el BFF firma una URL al pedirla.';


--
-- Name: COLUMN payment_proofs.original_name; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.original_name IS 'Nombre del archivo que subió el navegador, saneado; nulo para el efectivo.';


--
-- Name: COLUMN payment_proofs.content_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.content_type IS 'Tipo del voucher deducido de su contenido (RF-15); nulo para el efectivo.';


--
-- Name: COLUMN payment_proofs.size_bytes; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.size_bytes IS 'Tamaño del voucher en bytes (RF-15, hasta 5 MB); nulo para el efectivo.';


--
-- Name: COLUMN payment_proofs.uploaded_by; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.uploaded_by IS 'Quién agregó el comprobante (RN-22): GUEST o ADMIN.';


--
-- Name: COLUMN payment_proofs.received_on; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.received_on IS 'Día en que la administración recibió el dinero, en un pago directo (A5.1); nulo para lo que sube el huésped.';


--
-- Name: COLUMN payment_proofs.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.created_date IS 'Cuándo se agregó el comprobante.';


--
-- Name: COLUMN payment_proofs.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.last_modified_date IS 'Último cambio del comprobante (una corrección o la verificación).';


--
-- Name: COLUMN payment_proofs.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.created_by_id IS 'Usuario que agregó el comprobante.';


--
-- Name: COLUMN payment_proofs.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_proofs.last_modified_by_id IS 'Usuario del último cambio del comprobante.';


--
-- Name: payment_proofs_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE payment_proofs_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: payment_reviews; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE payment_reviews (
    id bigint NOT NULL,
    payment_id bigint NOT NULL,
    decision character varying(20) NOT NULL,
    reason character varying(500),
    reviewed_at timestamp with time zone NOT NULL,
    reviewed_by_id bigint NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    CONSTRAINT ck_payment_reviews_decision CHECK (((decision)::text = ANY ((ARRAY['APPROVED'::character varying, 'REJECTED'::character varying])::text[]))),
    CONSTRAINT ck_payment_reviews_reason CHECK ((((decision)::text <> 'REJECTED'::text) OR ((reason IS NOT NULL) AND (length(btrim((reason)::text)) > 0))))
);


--
-- Name: TABLE payment_reviews; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE payment_reviews IS 'Decisiones sobre un pago (RN-05, TAR-239, TAR-230): un pago rechazado se corrige y se revisa de nuevo, así que puede tener varias; no se borran.';


--
-- Name: COLUMN payment_reviews.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.id IS 'Identificador de la decisión (BIGINT de la secuencia payment_reviews_seq); interno, el BFF no lo muestra.';


--
-- Name: COLUMN payment_reviews.payment_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.payment_id IS 'Pago sobre el que se decidió.';


--
-- Name: COLUMN payment_reviews.decision; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.decision IS 'APPROVED o REJECTED.';


--
-- Name: COLUMN payment_reviews.reason; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.reason IS 'Motivo del rechazo (RN-05), visible solo en la app para el huésped (D-34d); nulo en una aprobación.';


--
-- Name: COLUMN payment_reviews.reviewed_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.reviewed_at IS 'Cuándo se decidió.';


--
-- Name: COLUMN payment_reviews.reviewed_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.reviewed_by_id IS 'Administrador que decidió (TAR-230); solo se muestra en las vistas del administrador.';


--
-- Name: COLUMN payment_reviews.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.created_date IS 'Cuándo se guardó la decisión.';


--
-- Name: COLUMN payment_reviews.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.last_modified_date IS 'Igual a created_date: una decisión no cambia.';


--
-- Name: COLUMN payment_reviews.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.created_by_id IS 'Usuario que guardó la decisión.';


--
-- Name: COLUMN payment_reviews.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payment_reviews.last_modified_by_id IS 'Usuario del último cambio; una decisión no cambia.';


--
-- Name: payment_reviews_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE payment_reviews_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: payments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE payments (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    contract_id bigint,
    stay_id bigint,
    period date,
    amount numeric(10,2) NOT NULL,
    status character varying(20) DEFAULT 'PENDING'::character varying NOT NULL,
    rejection_reason character varying(500),
    reviewed_at timestamp with time zone,
    reviewed_by_id bigint,
    recorded_by character varying(20) NOT NULL,
    version bigint DEFAULT 0 NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    submitted_at timestamp with time zone NOT NULL,
    verified_amount numeric(10,2),
    CONSTRAINT ck_payments_amount CHECK ((amount > (0)::numeric)),
    CONSTRAINT ck_payments_period_first_day CHECK (((period IS NULL) OR (EXTRACT(day FROM period) = (1)::numeric))),
    CONSTRAINT ck_payments_recorded_by CHECK (((recorded_by)::text = ANY ((ARRAY['GUEST'::character varying, 'ADMIN'::character varying])::text[]))),
    CONSTRAINT ck_payments_rejection_reason CHECK ((((status)::text <> ALL ((ARRAY['REJECTED'::character varying, 'SUPERSEDED'::character varying])::text[])) OR ((rejection_reason IS NOT NULL) AND (length(btrim((rejection_reason)::text)) > 0)))),
    CONSTRAINT ck_payments_review CHECK (((((status)::text = 'PENDING'::text) AND (reviewed_at IS NULL) AND (reviewed_by_id IS NULL)) OR (((status)::text <> 'PENDING'::text) AND (reviewed_at IS NOT NULL) AND (reviewed_by_id IS NOT NULL)))),
    CONSTRAINT ck_payments_status CHECK (((status)::text = ANY ((ARRAY['PENDING'::character varying, 'APPROVED'::character varying, 'REJECTED'::character varying, 'SUPERSEDED'::character varying])::text[]))),
    CONSTRAINT ck_payments_target CHECK ((((contract_id IS NOT NULL) AND (period IS NOT NULL) AND (stay_id IS NULL)) OR ((stay_id IS NOT NULL) AND (contract_id IS NULL) AND (period IS NULL)))),
    CONSTRAINT ck_payments_verified_amount CHECK (((((status)::text = 'APPROVED'::text) AND (verified_amount IS NOT NULL) AND (verified_amount >= (0)::numeric)) OR (((status)::text <> 'APPROVED'::text) AND (verified_amount IS NULL))))
);


--
-- Name: TABLE payments; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE payments IS 'Pagos de un período de un contrato o de una estadía (RN-02, RN-03), con sus comprobantes en payment_proofs (RN-22) y sus decisiones en payment_reviews. Un rechazado se corrige y se envía de nuevo (RN-05). No se borran.';


--
-- Name: COLUMN payments.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.id IS 'Identificador del pago (BIGINT de la secuencia payments_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN payments.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.guest_id IS 'Huésped que paga (RN-09: solo ve los suyos).';


--
-- Name: COLUMN payments.contract_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.contract_id IS 'Contrato al que pertenece el período; NULL en el pago de una estadía.';


--
-- Name: COLUMN payments.stay_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.stay_id IS 'Estadía que paga un huésped temporal (RN-03); NULL en el pago de un período de contrato.';


--
-- Name: COLUMN payments.period; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.period IS 'Primer día del mes que se paga (RN-02, sin prorrateo); NULL en el pago de una estadía.';


--
-- Name: COLUMN payments.amount; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.amount IS 'Suma de los montos declarados de sus comprobantes, en soles (RN-16).';


--
-- Name: COLUMN payments.status; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.status IS 'PENDING, APPROVED o REJECTED; SUPERSEDED es un rechazo de antes de TAR-239 que otro pago del mismo período o estadía reemplazó: queda como historia y se muestra como REJECTED.';


--
-- Name: COLUMN payments.rejection_reason; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.rejection_reason IS 'Motivo del último rechazo mientras el pago sigue rechazado (RN-05, D-34d); la historia de motivos está en payment_reviews.';


--
-- Name: COLUMN payments.reviewed_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.reviewed_at IS 'Cuándo se decidió por última vez; nulo mientras está pendiente (también después de una corrección que lo envía de nuevo).';


--
-- Name: COLUMN payments.reviewed_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.reviewed_by_id IS 'Administrador de la última decisión (TAR-230); nulo mientras está pendiente.';


--
-- Name: COLUMN payments.recorded_by; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.recorded_by IS 'GUEST (subió su voucher) o ADMIN (lo registró en su nombre, RN-23); lo fija el servidor.';


--
-- Name: COLUMN payments.version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.version IS 'Versión para el bloqueo optimista: dos resoluciones simultáneas no se pisan.';


--
-- Name: COLUMN payments.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.created_date IS 'Fecha de creación del registro (auditoría); es cuándo se subió el voucher.';


--
-- Name: COLUMN payments.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN payments.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN payments.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN payments.submitted_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.submitted_at IS 'Último envío del pago (TAR-239): al crearlo, y otra vez cuando el huésped corrige uno rechazado. Ordena la cola de revisión.';


--
-- Name: COLUMN payments.verified_amount; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN payments.verified_amount IS 'Suma de los montos verificados de sus comprobantes al aprobar (RN-16); nula mientras no está aprobado.';


--
-- Name: payments_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE payments_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: refresh_tokens; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE refresh_tokens (
    id bigint NOT NULL,
    session_id bigint NOT NULL,
    token_hash character varying(64) NOT NULL,
    issued_at timestamp with time zone NOT NULL,
    rotated_at timestamp with time zone,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint
);


--
-- Name: TABLE refresh_tokens; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE refresh_tokens IS 'Refresh tokens de cada sesión (TAR-228); a lo sumo uno sin rotar por sesión. Uno ya rotado que vuelve a presentarse cierra la sesión.';


--
-- Name: COLUMN refresh_tokens.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refresh_tokens.id IS 'Identificador interno del refresh token.';


--
-- Name: COLUMN refresh_tokens.session_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refresh_tokens.session_id IS 'Sesión (familia de rotación) a la que pertenece.';


--
-- Name: COLUMN refresh_tokens.token_hash; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refresh_tokens.token_hash IS 'SHA-256 de la parte secreta del refresh token; el token nunca se guarda en claro.';


--
-- Name: COLUMN refresh_tokens.issued_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refresh_tokens.issued_at IS 'Cuándo se emitió.';


--
-- Name: COLUMN refresh_tokens.rotated_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refresh_tokens.rotated_at IS 'Cuándo se cambió por uno nuevo; desde 30 segundos después, presentarlo es una reutilización.';


--
-- Name: COLUMN refresh_tokens.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refresh_tokens.created_date IS 'Auditoría: cuándo se creó la fila.';


--
-- Name: COLUMN refresh_tokens.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refresh_tokens.last_modified_date IS 'Auditoría: última modificación de la fila.';


--
-- Name: COLUMN refresh_tokens.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refresh_tokens.created_by_id IS 'Auditoría: usuario que creó la fila.';


--
-- Name: COLUMN refresh_tokens.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refresh_tokens.last_modified_by_id IS 'Auditoría: usuario que modificó la fila por última vez.';


--
-- Name: refresh_tokens_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE refresh_tokens_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: refunds; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE refunds (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    from_payment_id bigint NOT NULL,
    amount numeric(10,2) NOT NULL,
    refunded_on date NOT NULL,
    method character varying(50) NOT NULL,
    note character varying(500),
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    CONSTRAINT ck_refunds_amount CHECK ((amount > (0)::numeric)),
    CONSTRAINT ck_refunds_method CHECK ((length(btrim((method)::text)) > 0)),
    CONSTRAINT ck_refunds_note CHECK (((note IS NULL) OR (length(btrim((note)::text)) > 0)))
);


--
-- Name: TABLE refunds; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE refunds IS 'Devoluciones de Quipu a un huésped desde su crédito pendiente (RF-24, RN-39, TAR-240); en el MVP no se editan ni se borran.';


--
-- Name: COLUMN refunds.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.id IS 'Identificador de la devolución (BIGINT de la secuencia refunds_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN refunds.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.guest_id IS 'Huésped al que se devolvió, activo o inactivo.';


--
-- Name: COLUMN refunds.from_payment_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.from_payment_id IS 'Pago cuyo excedente empezó a devolver: el más antiguo con crédito pendiente al registrarla.';


--
-- Name: COLUMN refunds.amount; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.amount IS 'Monto devuelto en soles, mayor que 0 y no más que el crédito pendiente del huésped (RN-38).';


--
-- Name: COLUMN refunds.refunded_on; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.refunded_on IS 'Cuándo se devolvió el dinero, nunca en el futuro; la devolución cuenta en el mes de esta fecha (RN-39).';


--
-- Name: COLUMN refunds.method; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.method IS 'Cómo se devolvió, en texto libre (Yape, transferencia).';


--
-- Name: COLUMN refunds.note; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.note IS 'Nota opcional de hasta 500 caracteres; nula si no hay.';


--
-- Name: COLUMN refunds.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.created_date IS 'Cuándo se registró la devolución.';


--
-- Name: COLUMN refunds.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.last_modified_date IS 'Igual a created_date: una devolución no cambia.';


--
-- Name: COLUMN refunds.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.created_by_id IS 'Administrador que registró la devolución.';


--
-- Name: COLUMN refunds.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN refunds.last_modified_by_id IS 'Usuario del último cambio; una devolución no cambia.';


--
-- Name: refunds_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE refunds_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: sessions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE sessions (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    sid_hash character varying(64) NOT NULL,
    security_version bigint NOT NULL,
    temporary boolean NOT NULL,
    absolute_expires_at timestamp with time zone NOT NULL,
    last_used_at timestamp with time zone NOT NULL,
    revoked_at timestamp with time zone,
    revoked_reason character varying(20),
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    CONSTRAINT ck_sessions_revoked CHECK (((revoked_at IS NULL) = (revoked_reason IS NULL))),
    CONSTRAINT ck_sessions_revoked_reason CHECK (((revoked_reason)::text = ANY ((ARRAY['LOGOUT'::character varying, 'REUSE'::character varying, 'PASSWORD_CHANGE'::character varying, 'INVALIDATED'::character varying])::text[]))),
    CONSTRAINT ck_sessions_security_version CHECK ((security_version >= 0))
);


--
-- Name: TABLE sessions; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE sessions IS 'Sesión abierta con login o activación (TAR-228); varias por cuenta, una por dispositivo. El access token la nombra con el claim sid.';


--
-- Name: COLUMN sessions.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.id IS 'Identificador interno de la sesión.';


--
-- Name: COLUMN sessions.user_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.user_id IS 'Cuenta dueña de la sesión.';


--
-- Name: COLUMN sessions.sid_hash; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.sid_hash IS 'SHA-256 del sid (TAR-227) que llevan el access token y el refresh token; el sid nunca se guarda en claro.';


--
-- Name: COLUMN sessions.security_version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.security_version IS 'users.security_version con la que se emitió; si la cuenta cambió de contraseña o rol o se desactivó, el refresh ya no la renueva.';


--
-- Name: COLUMN sessions.temporary; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.temporary IS 'Abierta con una contraseña temporal (RF-12): solo puede elegir la contraseña y no tiene refresh token hasta hacerlo.';


--
-- Name: COLUMN sessions.absolute_expires_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.absolute_expires_at IS 'Tope de la sesión: 30 días desde el login (o el vencimiento de la contraseña temporal); ningún refresh lo extiende.';


--
-- Name: COLUMN sessions.last_used_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.last_used_at IS 'Último login o refresh; con 7 días sin uso el refresh deja de renovarla.';


--
-- Name: COLUMN sessions.revoked_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.revoked_at IS 'Cuándo se cerró la sesión; desde entonces su access token y su refresh token se rechazan.';


--
-- Name: COLUMN sessions.revoked_reason; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.revoked_reason IS 'Por qué se cerró: LOGOUT, REUSE (se presentó un refresh ya rotado), PASSWORD_CHANGE (otra sesión cambió la contraseña) o INVALIDATED (la cuenta cambió o se desactivó, o la sesión venció).';


--
-- Name: COLUMN sessions.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.created_date IS 'Auditoría: cuándo se abrió la sesión.';


--
-- Name: COLUMN sessions.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.last_modified_date IS 'Auditoría: última modificación de la fila.';


--
-- Name: COLUMN sessions.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.created_by_id IS 'Auditoría: usuario que creó la fila (vacío, se abre sin sesión previa).';


--
-- Name: COLUMN sessions.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN sessions.last_modified_by_id IS 'Auditoría: usuario que modificó la fila por última vez.';


--
-- Name: sessions_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE sessions_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: stays; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE stays (
    id bigint NOT NULL,
    guest_id bigint NOT NULL,
    start_date date NOT NULL,
    end_date date NOT NULL,
    agreed_amount numeric(10,2) NOT NULL,
    version bigint DEFAULT 0 NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    created_by_id bigint,
    last_modified_by_id bigint,
    environment_id bigint,
    CONSTRAINT ck_stays_agreed_amount CHECK ((agreed_amount > (0)::numeric)),
    CONSTRAINT ck_stays_dates CHECK ((end_date >= start_date))
);


--
-- Name: TABLE stays; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE stays IS 'Estadías de los huéspedes temporales (RN-13): cada visita es una fila con sus fechas y su monto acordado. No se borran.';


--
-- Name: COLUMN stays.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.id IS 'Identificador de la estadía (BIGINT de la secuencia stays_seq); el BFF lo muestra enmascarado como UUID.';


--
-- Name: COLUMN stays.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.guest_id IS 'Huésped temporal al que pertenece la estadía.';


--
-- Name: COLUMN stays.start_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.start_date IS 'Primer día de la estadía, inclusive.';


--
-- Name: COLUMN stays.end_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.end_date IS 'Último día de la estadía, inclusive; no es anterior a start_date.';


--
-- Name: COLUMN stays.agreed_amount; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.agreed_amount IS 'Monto acordado en soles, mayor que 0.';


--
-- Name: COLUMN stays.version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.version IS 'Versión para el bloqueo optimista: dos ediciones simultáneas no se pisan.';


--
-- Name: COLUMN stays.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.created_date IS 'Fecha de creación del registro (auditoría).';


--
-- Name: COLUMN stays.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN stays.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN stays.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN stays.environment_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN stays.environment_id IS 'Ambiente que ocupa la estadía durante sus fechas (RN-20, TAR-237); nulo para una estadía registrada antes («Sin ambiente»).';


--
-- Name: stays_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE stays_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: users; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE users (
    id bigint NOT NULL,
    email character varying(200),
    document_type character varying(20) NOT NULL,
    document_number character varying(20) NOT NULL,
    password_hash character varying(255) NOT NULL,
    role character varying(20) NOT NULL,
    guest_id bigint,
    must_change_password boolean DEFAULT true NOT NULL,
    failed_login_attempts smallint DEFAULT 0 NOT NULL,
    locked_until timestamp with time zone,
    reset_token_hash character varying(255),
    reset_token_expires_at timestamp with time zone,
    status character varying(20) DEFAULT 'ACTIVE'::character varying NOT NULL,
    created_date timestamp with time zone DEFAULT now() NOT NULL,
    last_modified_date timestamp with time zone DEFAULT now() NOT NULL,
    password_changed_at timestamp with time zone,
    created_by_id bigint,
    last_modified_by_id bigint,
    name character varying(100),
    security_version bigint DEFAULT 0 NOT NULL,
    passkey_first_offer boolean DEFAULT false NOT NULL,
    CONSTRAINT ck_users_security_version CHECK ((security_version >= 0))
);


--
-- Name: TABLE users; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE users IS 'Cuentas de acceso al sistema (ADMIN y huéspedes).';


--
-- Name: COLUMN users.id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.id IS 'Identificador del usuario (BIGINT de la secuencia users_seq); el BFF no lo muestra tal cual.';


--
-- Name: COLUMN users.email; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.email IS 'Correo de la cuenta, opcional (D-33, RN-19); si existe, único sin distinguir mayúsculas.';


--
-- Name: COLUMN users.document_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.document_type IS 'Tipo de documento con el que se inicia sesión (el login es por documento, RF-08).';


--
-- Name: COLUMN users.document_number; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.document_number IS 'Número del documento con el que se inicia sesión; único junto con document_type.';


--
-- Name: COLUMN users.password_hash; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.password_hash IS 'Hash bcrypt de la contraseña; la contraseña en claro nunca se guarda.';


--
-- Name: COLUMN users.role; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.role IS 'ADMIN o GUEST.';


--
-- Name: COLUMN users.guest_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.guest_id IS 'Huésped asociado; NULL para ADMIN.';


--
-- Name: COLUMN users.must_change_password; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.must_change_password IS 'TRUE hasta que el usuario cambia la contraseña inicial (RF-12).';


--
-- Name: COLUMN users.failed_login_attempts; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.failed_login_attempts IS 'Intentos fallidos consecutivos de login; al llegar al límite la cuenta se bloquea un tiempo (RF-08) y un login correcto los reinicia.';


--
-- Name: COLUMN users.locked_until; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.locked_until IS 'Hasta cuándo está bloqueada la cuenta tras demasiados intentos fallidos (RF-08); NULL si no lo está.';


--
-- Name: COLUMN users.reset_token_hash; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.reset_token_hash IS 'SHA-256 del código de recuperación de contraseña o del enlace de activación de un administrador (RF-10); el código en claro nunca se guarda.';


--
-- Name: COLUMN users.reset_token_expires_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.reset_token_expires_at IS 'Vencimiento del código de recuperación (30 minutos desde su emisión); también da su hora de emisión, para no reemitirlo dentro de la ventana de espera.';


--
-- Name: COLUMN users.status; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.status IS 'ACTIVE o INACTIVE; una cuenta INACTIVE no puede iniciar sesión.';


--
-- Name: COLUMN users.created_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.created_date IS 'Fecha de creación del registro (auditoría).';


--
-- Name: COLUMN users.last_modified_date; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.last_modified_date IS 'Fecha de la última modificación del registro (auditoría).';


--
-- Name: COLUMN users.password_changed_at; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.password_changed_at IS 'Instante del último cambio o restablecimiento de contraseña; un token emitido antes ya no es válido (TAR-125). NULL si nunca se cambió.';


--
-- Name: COLUMN users.created_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.created_by_id IS 'Usuario con sesión que creó el registro (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN users.last_modified_by_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.last_modified_by_id IS 'Usuario con sesión que modificó el registro por última vez (auditoría); NULL si no hubo usuario.';


--
-- Name: COLUMN users.name; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.name IS 'Nombre completo de un administrador, que escribe al activar su cuenta (A0.5, TAR-127); nulo mientras no la activa y en las cuentas de huésped, cuyo nombre vive en guests.';


--
-- Name: COLUMN users.security_version; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.security_version IS 'Versión de seguridad de la cuenta; un JWT solo es válido si conserva esta versión. Se incrementa al cambiar contraseña, rol o desactivar la cuenta.';


--
-- Name: COLUMN users.passkey_first_offer; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN users.passkey_first_offer IS 'TRUE mientras el primer ofrecimiento de passkey tras la activación no se haya rechazado ni usado.';


--
-- Name: users_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE users_seq
    START WITH 1
    INCREMENT BY 50
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: access_grants access_grants_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY access_grants
    ADD CONSTRAINT access_grants_pkey PRIMARY KEY (id);


--
-- Name: audit_event audit_event_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY audit_event
    ADD CONSTRAINT audit_event_pkey PRIMARY KEY (id);


--
-- Name: contracts contracts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY contracts
    ADD CONSTRAINT contracts_pkey PRIMARY KEY (id);


--
-- Name: environments environments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY environments
    ADD CONSTRAINT environments_pkey PRIMARY KEY (id);


--
-- Name: event_publication event_publication_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY event_publication
    ADD CONSTRAINT event_publication_pkey PRIMARY KEY (id);


--
-- Name: expenses expenses_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY expenses
    ADD CONSTRAINT expenses_pkey PRIMARY KEY (id);


--
-- Name: fines fines_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY fines
    ADD CONSTRAINT fines_pkey PRIMARY KEY (id);


--
-- Name: guest_consents guest_consents_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_consents
    ADD CONSTRAINT guest_consents_pkey PRIMARY KEY (id);


--
-- Name: guest_document_actions guest_document_actions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_actions
    ADD CONSTRAINT guest_document_actions_pkey PRIMARY KEY (id);


--
-- Name: guest_document_deletions guest_document_deletions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_deletions
    ADD CONSTRAINT guest_document_deletions_pkey PRIMARY KEY (id);


--
-- Name: guest_document_purges guest_document_purges_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_purges
    ADD CONSTRAINT guest_document_purges_pkey PRIMARY KEY (id);


--
-- Name: guest_documents guest_documents_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_documents
    ADD CONSTRAINT guest_documents_pkey PRIMARY KEY (id);


--
-- Name: guest_email_verifications guest_email_verifications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_email_verifications
    ADD CONSTRAINT guest_email_verifications_pkey PRIMARY KEY (guest_id);


--
-- Name: guests guests_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guests
    ADD CONSTRAINT guests_pkey PRIMARY KEY (id);


--
-- Name: notification_reads notification_reads_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY notification_reads
    ADD CONSTRAINT notification_reads_pkey PRIMARY KEY (notification_id, user_id);


--
-- Name: notifications notifications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY notifications
    ADD CONSTRAINT notifications_pkey PRIMARY KEY (id);


--
-- Name: passkey_ceremony passkey_ceremony_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY passkey_ceremony
    ADD CONSTRAINT passkey_ceremony_pkey PRIMARY KEY (id);


--
-- Name: passkey_credential passkey_credential_credential_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY passkey_credential
    ADD CONSTRAINT passkey_credential_credential_id_key UNIQUE (credential_id);


--
-- Name: passkey_credential passkey_credential_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY passkey_credential
    ADD CONSTRAINT passkey_credential_pkey PRIMARY KEY (id);


--
-- Name: passkey_user passkey_user_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY passkey_user
    ADD CONSTRAINT passkey_user_pkey PRIMARY KEY (user_id);


--
-- Name: passkey_user passkey_user_user_handle_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY passkey_user
    ADD CONSTRAINT passkey_user_user_handle_key UNIQUE (user_handle);


--
-- Name: payment_proofs payment_proofs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_proofs
    ADD CONSTRAINT payment_proofs_pkey PRIMARY KEY (id);


--
-- Name: payment_reviews payment_reviews_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_reviews
    ADD CONSTRAINT payment_reviews_pkey PRIMARY KEY (id);


--
-- Name: payments payments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payments
    ADD CONSTRAINT payments_pkey PRIMARY KEY (id);


--
-- Name: refresh_tokens refresh_tokens_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refresh_tokens
    ADD CONSTRAINT refresh_tokens_pkey PRIMARY KEY (id);


--
-- Name: refunds refunds_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refunds
    ADD CONSTRAINT refunds_pkey PRIMARY KEY (id);


--
-- Name: sessions sessions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY sessions
    ADD CONSTRAINT sessions_pkey PRIMARY KEY (id);


--
-- Name: stays stays_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY stays
    ADD CONSTRAINT stays_pkey PRIMARY KEY (id);


--
-- Name: access_grants uq_access_grants_token_hash; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY access_grants
    ADD CONSTRAINT uq_access_grants_token_hash UNIQUE (token_hash);


--
-- Name: environments uq_environments_code; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY environments
    ADD CONSTRAINT uq_environments_code UNIQUE (code);


--
-- Name: guest_consents uq_guest_consents_guest_version; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_consents
    ADD CONSTRAINT uq_guest_consents_guest_version UNIQUE (guest_id, consent_version);


--
-- Name: CONSTRAINT uq_guest_consents_guest_version ON guest_consents; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON CONSTRAINT uq_guest_consents_guest_version ON guest_consents IS 'Un consentimiento por huésped y versión del texto (D-49): aceptar de nuevo la misma versión no deja otro registro.';


--
-- Name: guest_document_actions uq_guest_document_actions_document; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_actions
    ADD CONSTRAINT uq_guest_document_actions_document UNIQUE (document_id);


--
-- Name: guest_document_deletions uq_guest_document_deletions_document; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_deletions
    ADD CONSTRAINT uq_guest_document_deletions_document UNIQUE (document_id);


--
-- Name: guest_document_purges uq_guest_document_purges_storage_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_purges
    ADD CONSTRAINT uq_guest_document_purges_storage_key UNIQUE (storage_key);


--
-- Name: guest_documents uq_guest_documents_storage_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_documents
    ADD CONSTRAINT uq_guest_documents_storage_key UNIQUE (storage_key);


--
-- Name: guests uq_guests_document; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guests
    ADD CONSTRAINT uq_guests_document UNIQUE (document_type, document_number);


--
-- Name: notifications uq_notifications_event_type; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY notifications
    ADD CONSTRAINT uq_notifications_event_type UNIQUE (event_id, type);


--
-- Name: payment_proofs uq_payment_proofs_file_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_proofs
    ADD CONSTRAINT uq_payment_proofs_file_key UNIQUE (file_key);


--
-- Name: refresh_tokens uq_refresh_tokens_token_hash; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refresh_tokens
    ADD CONSTRAINT uq_refresh_tokens_token_hash UNIQUE (token_hash);


--
-- Name: sessions uq_sessions_sid_hash; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY sessions
    ADD CONSTRAINT uq_sessions_sid_hash UNIQUE (sid_hash);


--
-- Name: users uq_users_document; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY users
    ADD CONSTRAINT uq_users_document UNIQUE (document_type, document_number);


--
-- Name: users users_email_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY users
    ADD CONSTRAINT users_email_key UNIQUE (email);


--
-- Name: users users_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY users
    ADD CONSTRAINT users_pkey PRIMARY KEY (id);


--
-- Name: event_publication_by_completion_date_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX event_publication_by_completion_date_idx ON event_publication USING btree (completion_date);


--
-- Name: event_publication_serialized_event_hash_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX event_publication_serialized_event_hash_idx ON event_publication USING hash (serialized_event);


--
-- Name: ix_audit_event_actor; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_audit_event_actor ON audit_event USING btree (actor_user_id, occurred_at DESC) WHERE (actor_user_id IS NOT NULL);


--
-- Name: ix_audit_event_guest; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_audit_event_guest ON audit_event USING btree (guest_id, occurred_at DESC) WHERE (guest_id IS NOT NULL);


--
-- Name: ix_audit_event_occurred_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_audit_event_occurred_at ON audit_event USING btree (occurred_at DESC);


--
-- Name: ix_audit_event_subject; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_audit_event_subject ON audit_event USING btree (subject, occurred_at DESC);


--
-- Name: ix_contracts_created_date_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_contracts_created_date_id ON contracts USING btree (created_date DESC, id DESC);


--
-- Name: ix_contracts_environment; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_contracts_environment ON contracts USING btree (environment_id);


--
-- Name: ix_contracts_guest; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_contracts_guest ON contracts USING btree (guest_id);


--
-- Name: ix_expenses_month_created_date_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_expenses_month_created_date_id ON expenses USING btree (month, created_date, id);


--
-- Name: ix_fines_month; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_fines_month ON fines USING btree (month);


--
-- Name: ix_guest_consents_guest; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_guest_consents_guest ON guest_consents USING btree (guest_id, accepted_at DESC, id DESC);


--
-- Name: ix_guest_document_actions_guest; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_guest_document_actions_guest ON guest_document_actions USING btree (guest_id, created_date DESC, id DESC);


--
-- Name: ix_guest_document_deletions_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_guest_document_deletions_created ON guest_document_deletions USING btree (created_date, id);


--
-- Name: ix_guest_documents_guest; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_guest_documents_guest ON guest_documents USING btree (guest_id, created_date, id);


--
-- Name: ix_notifications_administrators; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_notifications_administrators ON notifications USING btree (created_at DESC, id DESC) WHERE ((audience)::text = 'ADMINISTRATORS'::text);


--
-- Name: ix_notifications_created_at; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_notifications_created_at ON notifications USING btree (created_at);


--
-- Name: ix_notifications_guest; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_notifications_guest ON notifications USING btree (guest_id, created_at DESC, id DESC) WHERE ((audience)::text = 'GUEST'::text);


--
-- Name: ix_payment_proofs_payment; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_payment_proofs_payment ON payment_proofs USING btree (payment_id, id);


--
-- Name: ix_payment_reviews_payment; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_payment_reviews_payment ON payment_reviews USING btree (payment_id, reviewed_at, id);


--
-- Name: ix_payments_contract_period; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_payments_contract_period ON payments USING btree (contract_id, period);


--
-- Name: ix_payments_guest_status_period; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_payments_guest_status_period ON payments USING btree (guest_id, status, period);


--
-- Name: ix_payments_history; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_payments_history ON payments USING btree (guest_id, created_date DESC, id DESC);


--
-- Name: ix_payments_period_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_payments_period_status ON payments USING btree (period, status);


--
-- Name: ix_payments_queue; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_payments_queue ON payments USING btree (status, submitted_at, id);


--
-- Name: ix_payments_stay; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_payments_stay ON payments USING btree (stay_id);


--
-- Name: ix_payments_submitted; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_payments_submitted ON payments USING btree (submitted_at, id);


--
-- Name: ix_refresh_tokens_session; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_refresh_tokens_session ON refresh_tokens USING btree (session_id);


--
-- Name: ix_refunds_from_payment; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_refunds_from_payment ON refunds USING btree (from_payment_id);


--
-- Name: ix_refunds_guest; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_refunds_guest ON refunds USING btree (guest_id);


--
-- Name: ix_refunds_refunded_on; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_refunds_refunded_on ON refunds USING btree (refunded_on, created_date, id);


--
-- Name: ix_sessions_user; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_sessions_user ON sessions USING btree (user_id);


--
-- Name: ix_stays_end_date_start_date; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_stays_end_date_start_date ON stays USING btree (end_date, start_date);


--
-- Name: ix_stays_environment_dates; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_stays_environment_dates ON stays USING btree (environment_id, start_date, end_date) WHERE (environment_id IS NOT NULL);


--
-- Name: ix_stays_guest; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_stays_guest ON stays USING btree (guest_id, start_date DESC, id DESC);


--
-- Name: ix_stays_start_date; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ix_stays_start_date ON stays USING btree (start_date);


--
-- Name: passkey_active_user_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX passkey_active_user_idx ON passkey_credential USING btree (user_id, created_at) WHERE (revoked_at IS NULL);


--
-- Name: passkey_ceremony_expiry_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX passkey_ceremony_expiry_idx ON passkey_ceremony USING btree (expires_at);


--
-- Name: uq_access_grants_live; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_access_grants_live ON access_grants USING btree (guest_id) WHERE ((used_at IS NULL) AND (revoked_at IS NULL));


--
-- Name: uq_payments_live_period; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_payments_live_period ON payments USING btree (contract_id, period) WHERE ((status)::text = ANY ((ARRAY['PENDING'::character varying, 'APPROVED'::character varying, 'REJECTED'::character varying])::text[]));


--
-- Name: uq_payments_live_stay; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_payments_live_stay ON payments USING btree (stay_id) WHERE ((status)::text = ANY ((ARRAY['PENDING'::character varying, 'APPROVED'::character varying, 'REJECTED'::character varying])::text[]));


--
-- Name: uq_users_email_lower; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_users_email_lower ON users USING btree (lower((email)::text));


--
-- Name: uq_users_guest; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_users_guest ON users USING btree (guest_id) WHERE (guest_id IS NOT NULL);


--
-- Name: uq_users_reset_token_hash; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_users_reset_token_hash ON users USING btree (reset_token_hash) WHERE (reset_token_hash IS NOT NULL);


--
-- Name: audit_event trg_audit_event_immutable; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_audit_event_immutable BEFORE DELETE OR UPDATE ON audit_event FOR EACH ROW EXECUTE FUNCTION reject_onboarding_record_change();


--
-- Name: guest_consents trg_guest_consents_immutable; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_guest_consents_immutable BEFORE DELETE OR UPDATE ON guest_consents FOR EACH ROW EXECUTE FUNCTION reject_onboarding_record_change();


--
-- Name: guest_document_actions trg_guest_document_actions_immutable; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_guest_document_actions_immutable BEFORE DELETE OR UPDATE ON guest_document_actions FOR EACH ROW EXECUTE FUNCTION reject_onboarding_record_change();


--
-- Name: guest_documents trg_guest_documents_delete_with_evidence; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_guest_documents_delete_with_evidence BEFORE DELETE ON guest_documents FOR EACH ROW EXECUTE FUNCTION require_guest_document_action();


--
-- Name: guest_documents trg_guest_documents_immutable; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_guest_documents_immutable BEFORE UPDATE ON guest_documents FOR EACH ROW EXECUTE FUNCTION reject_onboarding_record_change();


--
-- Name: access_grants access_grants_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY access_grants
    ADD CONSTRAINT access_grants_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: access_grants access_grants_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY access_grants
    ADD CONSTRAINT access_grants_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: contracts contracts_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY contracts
    ADD CONSTRAINT contracts_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: contracts contracts_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY contracts
    ADD CONSTRAINT contracts_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: environments environments_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY environments
    ADD CONSTRAINT environments_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: environments environments_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY environments
    ADD CONSTRAINT environments_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: expenses expenses_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY expenses
    ADD CONSTRAINT expenses_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: expenses expenses_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY expenses
    ADD CONSTRAINT expenses_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: fines fines_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY fines
    ADD CONSTRAINT fines_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: fines fines_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY fines
    ADD CONSTRAINT fines_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: access_grants fk_access_grants_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY access_grants
    ADD CONSTRAINT fk_access_grants_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: contracts fk_contracts_environment; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY contracts
    ADD CONSTRAINT fk_contracts_environment FOREIGN KEY (environment_id) REFERENCES environments(id);


--
-- Name: contracts fk_contracts_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY contracts
    ADD CONSTRAINT fk_contracts_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: expenses fk_expenses_environment; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY expenses
    ADD CONSTRAINT fk_expenses_environment FOREIGN KEY (environment_id) REFERENCES environments(id);


--
-- Name: fines fk_fines_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY fines
    ADD CONSTRAINT fk_fines_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: guest_consents fk_guest_consents_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_consents
    ADD CONSTRAINT fk_guest_consents_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: guest_document_actions fk_guest_document_actions_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_actions
    ADD CONSTRAINT fk_guest_document_actions_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: guest_documents fk_guest_documents_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_documents
    ADD CONSTRAINT fk_guest_documents_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: guests fk_guests_environment; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guests
    ADD CONSTRAINT fk_guests_environment FOREIGN KEY (current_environment_id) REFERENCES environments(id);


--
-- Name: payment_proofs fk_payment_proofs_payment; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_proofs
    ADD CONSTRAINT fk_payment_proofs_payment FOREIGN KEY (payment_id) REFERENCES payments(id);


--
-- Name: payment_reviews fk_payment_reviews_payment; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_reviews
    ADD CONSTRAINT fk_payment_reviews_payment FOREIGN KEY (payment_id) REFERENCES payments(id);


--
-- Name: payment_reviews fk_payment_reviews_reviewed_by; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_reviews
    ADD CONSTRAINT fk_payment_reviews_reviewed_by FOREIGN KEY (reviewed_by_id) REFERENCES users(id);


--
-- Name: payments fk_payments_contract; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payments
    ADD CONSTRAINT fk_payments_contract FOREIGN KEY (contract_id) REFERENCES contracts(id);


--
-- Name: payments fk_payments_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payments
    ADD CONSTRAINT fk_payments_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: payments fk_payments_reviewed_by; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payments
    ADD CONSTRAINT fk_payments_reviewed_by FOREIGN KEY (reviewed_by_id) REFERENCES users(id);


--
-- Name: payments fk_payments_stay; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payments
    ADD CONSTRAINT fk_payments_stay FOREIGN KEY (stay_id) REFERENCES stays(id);


--
-- Name: refunds fk_refunds_from_payment; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refunds
    ADD CONSTRAINT fk_refunds_from_payment FOREIGN KEY (from_payment_id) REFERENCES payments(id);


--
-- Name: refunds fk_refunds_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refunds
    ADD CONSTRAINT fk_refunds_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: stays fk_stays_environment; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY stays
    ADD CONSTRAINT fk_stays_environment FOREIGN KEY (environment_id) REFERENCES environments(id);


--
-- Name: stays fk_stays_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY stays
    ADD CONSTRAINT fk_stays_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: users fk_users_guest; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY users
    ADD CONSTRAINT fk_users_guest FOREIGN KEY (guest_id) REFERENCES guests(id);


--
-- Name: guest_consents guest_consents_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_consents
    ADD CONSTRAINT guest_consents_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: guest_consents guest_consents_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_consents
    ADD CONSTRAINT guest_consents_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: guest_document_actions guest_document_actions_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_actions
    ADD CONSTRAINT guest_document_actions_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: guest_document_actions guest_document_actions_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_actions
    ADD CONSTRAINT guest_document_actions_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: guest_document_deletions guest_document_deletions_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_deletions
    ADD CONSTRAINT guest_document_deletions_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: guest_document_deletions guest_document_deletions_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_deletions
    ADD CONSTRAINT guest_document_deletions_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: guest_document_purges guest_document_purges_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_purges
    ADD CONSTRAINT guest_document_purges_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: guest_document_purges guest_document_purges_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_document_purges
    ADD CONSTRAINT guest_document_purges_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: guest_documents guest_documents_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_documents
    ADD CONSTRAINT guest_documents_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: guest_documents guest_documents_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_documents
    ADD CONSTRAINT guest_documents_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: guest_email_verifications guest_email_verifications_guest_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guest_email_verifications
    ADD CONSTRAINT guest_email_verifications_guest_id_fkey FOREIGN KEY (guest_id) REFERENCES guests(id) ON DELETE CASCADE;


--
-- Name: guests guests_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guests
    ADD CONSTRAINT guests_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: guests guests_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY guests
    ADD CONSTRAINT guests_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: notification_reads notification_reads_notification_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY notification_reads
    ADD CONSTRAINT notification_reads_notification_id_fkey FOREIGN KEY (notification_id) REFERENCES notifications(id) ON DELETE CASCADE;


--
-- Name: passkey_ceremony passkey_ceremony_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY passkey_ceremony
    ADD CONSTRAINT passkey_ceremony_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE;


--
-- Name: passkey_credential passkey_credential_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY passkey_credential
    ADD CONSTRAINT passkey_credential_user_id_fkey FOREIGN KEY (user_id) REFERENCES passkey_user(user_id) ON DELETE CASCADE;


--
-- Name: passkey_user passkey_user_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY passkey_user
    ADD CONSTRAINT passkey_user_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE;


--
-- Name: payment_proofs payment_proofs_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_proofs
    ADD CONSTRAINT payment_proofs_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: payment_proofs payment_proofs_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_proofs
    ADD CONSTRAINT payment_proofs_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: payment_reviews payment_reviews_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_reviews
    ADD CONSTRAINT payment_reviews_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: payment_reviews payment_reviews_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payment_reviews
    ADD CONSTRAINT payment_reviews_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: payments payments_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payments
    ADD CONSTRAINT payments_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: payments payments_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY payments
    ADD CONSTRAINT payments_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: refresh_tokens refresh_tokens_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refresh_tokens
    ADD CONSTRAINT refresh_tokens_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: refresh_tokens refresh_tokens_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refresh_tokens
    ADD CONSTRAINT refresh_tokens_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: refresh_tokens refresh_tokens_session_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refresh_tokens
    ADD CONSTRAINT refresh_tokens_session_id_fkey FOREIGN KEY (session_id) REFERENCES sessions(id) ON DELETE CASCADE;


--
-- Name: refunds refunds_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refunds
    ADD CONSTRAINT refunds_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: refunds refunds_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY refunds
    ADD CONSTRAINT refunds_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: sessions sessions_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY sessions
    ADD CONSTRAINT sessions_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: sessions sessions_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY sessions
    ADD CONSTRAINT sessions_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: sessions sessions_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY sessions
    ADD CONSTRAINT sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id);


--
-- Name: stays stays_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY stays
    ADD CONSTRAINT stays_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: stays stays_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY stays
    ADD CONSTRAINT stays_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- Name: users users_created_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY users
    ADD CONSTRAINT users_created_by_id_fkey FOREIGN KEY (created_by_id) REFERENCES users(id);


--
-- Name: users users_last_modified_by_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY users
    ADD CONSTRAINT users_last_modified_by_id_fkey FOREIGN KEY (last_modified_by_id) REFERENCES users(id);


--
-- PostgreSQL database dump complete
--



-- TAR-387: Supabase concede por defecto a anon y authenticated todo lo que se crea en public, y su Data API
-- lo publicaría sin RLS. La aplicación no usa esa API: se revoca. Fuera de Supabase esos roles no existen.
DO $$
DECLARE
    api_role text;
    target CONSTANT text := current_schema();
BEGIN
    FOR api_role IN SELECT rolname FROM pg_roles WHERE rolname IN ('anon', 'authenticated') LOOP
        EXECUTE format('REVOKE ALL ON ALL TABLES IN SCHEMA %I FROM %I', target, api_role);
        EXECUTE format('REVOKE ALL ON ALL SEQUENCES IN SCHEMA %I FROM %I', target, api_role);
        EXECUTE format('REVOKE ALL ON ALL FUNCTIONS IN SCHEMA %I FROM %I', target, api_role);
        EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA %I REVOKE ALL ON TABLES FROM %I', target, api_role);
        EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA %I REVOKE ALL ON SEQUENCES FROM %I', target, api_role);
        EXECUTE format('ALTER DEFAULT PRIVILEGES IN SCHEMA %I REVOKE ALL ON FUNCTIONS FROM %I', target, api_role);
    END LOOP;
END $$;
