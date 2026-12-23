-- El primer ofrecimiento de passkey tras activar la cuenta: abierto hasta rechazarlo o registrar uno.
ALTER TABLE users ADD COLUMN passkey_first_offer boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN users.passkey_first_offer IS 'TRUE mientras el primer ofrecimiento de passkey tras la activación no se haya rechazado ni usado.';
