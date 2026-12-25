-- 0013_app_handoffs: requests of the iPhone app that the user confirms with a passkey on the server's own page
-- (docs/app-handoff.md). A row is one request: a sign-in, or one action that ends in an existing single-use ticket. It
-- lives 5 minutes, then 60 seconds after the approval, and is used once. Only the SHA-256 of the request and of the code
-- are stored; `challenge` is the PKCE S256 challenge. A row goes with the session that started it and with the passkey that
-- approved it. `client` and `action` have no CHECK, so a later one needs no new table. Forward-only; the previous Worker
-- version does not know the table and is not affected by it.

CREATE TABLE `app_handoffs` (
  `request_hash` text PRIMARY KEY NOT NULL,
  `client` text NOT NULL,
  `challenge` text NOT NULL,
  `action` text NOT NULL,
  `user_id` text,
  `session_hash` text,
  `desktop_id` text,
  `device_id` text,
  `mono_id` text,
  `created_at` integer NOT NULL,
  `expires_at` integer NOT NULL,
  `webauthn_challenge` text,
  `passkey_id` text,
  `code_hash` text,
  `used_at` integer,
  FOREIGN KEY (`user_id`) REFERENCES `users`(`id`) ON UPDATE no action ON DELETE cascade,
  FOREIGN KEY (`session_hash`) REFERENCES `sessions`(`id_hash`) ON UPDATE no action ON DELETE cascade,
  FOREIGN KEY (`desktop_id`) REFERENCES `desktops`(`id`) ON UPDATE no action ON DELETE cascade,
  FOREIGN KEY (`device_id`) REFERENCES `devices`(`id`) ON UPDATE no action ON DELETE cascade,
  FOREIGN KEY (`passkey_id`) REFERENCES `passkeys`(`id`) ON UPDATE no action ON DELETE cascade
);

CREATE UNIQUE INDEX `app_handoffs_code_hash_unique` ON `app_handoffs` (`code_hash`);
CREATE INDEX `app_handoffs_user_id_idx` ON `app_handoffs` (`user_id`);
CREATE INDEX `app_handoffs_session_hash_idx` ON `app_handoffs` (`session_hash`);
CREATE INDEX `app_handoffs_desktop_id_idx` ON `app_handoffs` (`desktop_id`);
CREATE INDEX `app_handoffs_device_id_idx` ON `app_handoffs` (`device_id`);
CREATE INDEX `app_handoffs_passkey_id_idx` ON `app_handoffs` (`passkey_id`);
CREATE INDEX `app_handoffs_expires_at_idx` ON `app_handoffs` (`expires_at`);
