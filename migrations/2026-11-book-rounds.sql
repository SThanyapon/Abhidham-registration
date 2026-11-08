-- ยืนยันการรับหนังสือ in rounds (รอบ): a ห้องเรียน may ship books more than once. class_instances.book_round
-- is the class's current round (book_confirmation_open = that round is open); admin/classes.php opens
-- the next one. A student confirms once per round: book_confirmations.round_no joins the UNIQUE key.
-- Existing confirmations become round 1.
-- Apply once, after 2026-11-book-confirmations.sql and before deploying the code that reads them.
-- Take a backup first (php cron/backup.php).

ALTER TABLE class_instances ADD book_round TINYINT UNSIGNED NOT NULL DEFAULT 1;

-- The old UNIQUE (student_id, class_instance_id) has the implicit name student_id. The new key is added
-- in the same statement, so the student_id foreign key always has an index starting with its column.
ALTER TABLE book_confirmations
    ADD round_no TINYINT UNSIGNED NOT NULL DEFAULT 1 AFTER class_instance_id,
    ADD UNIQUE KEY uq_book_round (student_id, class_instance_id, round_no),
    DROP INDEX student_id;
