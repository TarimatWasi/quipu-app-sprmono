-- Pilot invitations are managed by the database owner in each environment.
CREATE TABLE passkey_invitation (
    user_id bigint PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE
);

CREATE TABLE passkey_user (
    user_id bigint PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    user_handle varchar(43) NOT NULL UNIQUE
);

CREATE TABLE passkey_credential (
    id uuid PRIMARY KEY,
    credential_id varchar(1364) NOT NULL UNIQUE,
    user_id bigint NOT NULL REFERENCES passkey_user(user_id) ON DELETE CASCADE,
    public_key bytea NOT NULL,
    attestation bytea NOT NULL,
    signature_count bigint NOT NULL CHECK (signature_count BETWEEN 0 AND 4294967295),
    backup_eligible boolean NOT NULL,
    backup_state boolean NOT NULL,
    transports varchar(150) NOT NULL,
    name varchar(80) NOT NULL,
    created_at timestamptz NOT NULL,
    last_used_at timestamptz,
    revoked_at timestamptz
);

CREATE INDEX passkey_active_user_idx ON passkey_credential (user_id, created_at)
    WHERE revoked_at IS NULL;

CREATE TABLE passkey_ceremony (
    id uuid PRIMARY KEY,
    purpose varchar(8) NOT NULL,
    binding_hash char(64) NOT NULL,
    options jsonb NOT NULL,
    expires_at timestamptz NOT NULL,
    user_id bigint REFERENCES users(id) ON DELETE CASCADE,
    security_version bigint,
    name varchar(80),
    CHECK (
        (purpose = 'LOGIN' AND user_id IS NULL AND security_version IS NULL AND name IS NULL)
        OR
        (purpose = 'REGISTER' AND user_id IS NOT NULL AND security_version IS NOT NULL AND name IS NOT NULL)
    )
);

CREATE INDEX passkey_ceremony_expiry_idx ON passkey_ceremony (expires_at);


COMMENT ON TABLE passkey_invitation IS 'Cuentas invitadas al piloto de passkeys en este entorno.';
COMMENT ON COLUMN passkey_invitation.user_id IS 'Cuenta autorizada a registrar y usar passkeys.';

COMMENT ON TABLE passkey_user IS 'Identidad opaca de WebAuthn que se crea en el primer registro correcto.';
COMMENT ON COLUMN passkey_user.user_id IS 'Cuenta propietaria de la identidad WebAuthn.';
COMMENT ON COLUMN passkey_user.user_handle IS 'Identificador aleatorio y estable de la cuenta, en base64url.';

COMMENT ON TABLE passkey_credential IS 'Credenciales WebAuthn registradas y su historial de revocación.';
COMMENT ON COLUMN passkey_credential.id IS 'Identificador opaco que el BFF expone para gestionar la passkey.';
COMMENT ON COLUMN passkey_credential.credential_id IS 'Identificador WebAuthn del autenticador, en base64url.';
COMMENT ON COLUMN passkey_credential.user_id IS 'Cuenta propietaria de la passkey.';
COMMENT ON COLUMN passkey_credential.public_key IS 'Clave pública COSE verificada en el registro.';
COMMENT ON COLUMN passkey_credential.attestation IS 'Objeto CBOR de registro que necesita el verificador de Spring Security.';
COMMENT ON COLUMN passkey_credential.signature_count IS 'Contador de firmas observado en la última prueba válida.';
COMMENT ON COLUMN passkey_credential.backup_eligible IS 'Indicador WebAuthn de si la passkey admite copias de seguridad.';
COMMENT ON COLUMN passkey_credential.backup_state IS 'Último estado de respaldo verificado de la passkey.';
COMMENT ON COLUMN passkey_credential.transports IS 'Transportes WebAuthn admitidos, separados por comas.';
COMMENT ON COLUMN passkey_credential.name IS 'Nombre de la passkey elegido por su propietario.';
COMMENT ON COLUMN passkey_credential.created_at IS 'Instante en que se registró la passkey.';
COMMENT ON COLUMN passkey_credential.last_used_at IS 'Instante del último acceso válido, nulo antes del primer uso.';
COMMENT ON COLUMN passkey_credential.revoked_at IS 'Instante de revocación lógica, nulo mientras la credencial siga activa.';

COMMENT ON TABLE passkey_ceremony IS 'Desafíos WebAuthn vigentes hasta su consumo o purga.';
COMMENT ON COLUMN passkey_ceremony.id IS 'Identificador aleatorio entregado al navegador para completar el desafío.';
COMMENT ON COLUMN passkey_ceremony.purpose IS 'Operación autorizada, alta o inicio de sesión.';
COMMENT ON COLUMN passkey_ceremony.binding_hash IS 'SHA-256 del valor aleatorio de la cookie temporal o del identificador de sesión.';
COMMENT ON COLUMN passkey_ceremony.options IS 'Opciones WebAuthn que contienen el desafío y se comprueban al recibir la prueba.';
COMMENT ON COLUMN passkey_ceremony.expires_at IS 'Instante en que vence el desafío.';
COMMENT ON COLUMN passkey_ceremony.user_id IS 'Cuenta cuya contraseña autorizó el alta. Nulo para el acceso.';
COMMENT ON COLUMN passkey_ceremony.security_version IS 'Versión de seguridad de la cuenta al autorizar el alta. Nula para el acceso.';
COMMENT ON COLUMN passkey_ceremony.name IS 'Nombre de la credencial autorizada. Nulo para el acceso.';
