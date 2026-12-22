# Abhidham Registration — Application Design

Source: `App requirement.docx`. This document translates that requirement into a concrete
data model, feature breakdown, and folder structure for the PHP + MySQL implementation.

## 1. Actors

- **Student (public, no login)** — registers, checks in to sessions (or just views their attendance
  progress), and looks up their own student ID / registration status.
- **Admin/Staff (OTP login required)** — manages admin accounts, classes & schedules, approves
  enrollments, runs attendance reports, promotes students, imports student lists from CSV, edits
  student details, and runs backups. Access to each of the 8 backend features is granted
  per-user (not all admins can do all 8 things).

## 2. Core domain concepts

- **รุ่น (Batch/Cohort)** — a numbered intake (e.g. รุ่น 7). Drives the leading digit of the
  student ID and which registration form is currently open.
- **Class / Level** — a study level. Fixed progression path:
  `จูฬตรี → จูฬโท → จูฬเอก → มัชฌิมตรี → มัชฌิมโท → มัชฌิมเอก → มหาตรี → มหาโท → มหาเอก`
  (short names; pages show the full title, e.g. `จูฬอาภิธรรมิกะตรี (จูฬตรี)`).
  New registrations always start at `จูฬตรี` (requirement #14). Students imported from CSV
  (Feature 6) start at a level the admin chooses for that upload.
- **Session** — one class meeting/lecture, generated from a recurring schedule
  (e.g. every Tue & Thu) or edited individually.
- **Enrollment** — a student's registration record for a รุ่น, starting as `pending`
  until an admin approves it. CSV-imported students skip this and are stored as `approved`
  with their existing student ID.
- **Check-in** — an attendance record tying a student to a session.

## 3. Database schema

```sql
-- Batches
CREATE TABLE batches (
    id INT AUTO_INCREMENT PRIMARY KEY,
    batch_no INT NOT NULL UNIQUE,          -- e.g. 7 for รุ่น 7
    name VARCHAR(255),                     -- e.g. "รุ่น 7 ฉัฏฐญาณะ"
    registration_open BOOLEAN NOT NULL DEFAULT FALSE
);

-- Class levels (static reference data, seeded once)
CREATE TABLE class_levels (
    id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(100) NOT NULL UNIQUE,     -- full title + short name: จูฬอาภิธรรมิกะตรี (จูฬตรี), ...
    sort_order INT NOT NULL UNIQUE         -- 1..9, defines promotion order
);

-- One offering of a class level within a batch (this is what has sessions/schedule)
CREATE TABLE class_instances (
    id INT AUTO_INCREMENT PRIMARY KEY,
    batch_id INT NOT NULL REFERENCES batches(id),
    class_level_id INT NOT NULL REFERENCES class_levels(id),
    start_date DATE NULL, -- legacy, no longer written: the start date is the first non-cancelled session
    is_closed BOOLEAN NOT NULL DEFAULT FALSE, -- closed once the level is finished: no check-ins, schedule read-only
    book_confirmation_open BOOLEAN NOT NULL DEFAULT FALSE, -- the current ยืนยันการรับหนังสือ round is open (4.4)
    book_round TINYINT UNSIGNED NOT NULL DEFAULT 1, -- current ยืนยันการรับหนังสือ round (4.4)
    UNIQUE (batch_id, class_level_id)
);

-- Generated/edited session instances for a class_instance
CREATE TABLE sessions (
    id INT AUTO_INCREMENT PRIMARY KEY,
    class_instance_id INT NOT NULL REFERENCES class_instances(id),
    session_number INT NOT NULL,           -- 1, 2, 3, ... within the class
    session_date DATE NOT NULL,
    is_cancelled BOOLEAN NOT NULL DEFAULT FALSE,
    UNIQUE (class_instance_id, session_number)
);

-- Students
CREATE TABLE students (
    id INT AUTO_INCREMENT PRIMARY KEY,
    student_no VARCHAR(10) UNIQUE,         -- NULL until approved; see section 5 for format
    prefix VARCHAR(50) NOT NULL,           -- พระ, สิกขมานา, สามเณร, สามเณรี, แม่ชี, นาย, นาง, นางสาว, อื่นๆ
    prefix_other VARCHAR(100),             -- free text when prefix = "อื่นๆ"
    full_name VARCHAR(255) NOT NULL,       -- Name-Surname (Thai)
    age INT,
    address TEXT,                          -- street address, excluding the parts below
    country VARCHAR(100),                  -- "ประเทศไทย" for residents of Thailand, else free text
    province VARCHAR(100),                 -- จังหวัด (Thailand) / รัฐ (abroad)
    district VARCHAR(100),                 -- อำเภอ/เขต (Thailand) / เมือง (abroad)
    sub_district VARCHAR(100),             -- ตำบล/แขวง (Thailand only)
    postal_code VARCHAR(20),               -- 5 digits in Thailand, free text abroad
    phone VARCHAR(50) NOT NULL,            -- mobile
    line_name VARCHAR(255),                -- LINE display name
    line_id VARCHAR(100),                  -- LINE ID or the phone number registered with LINE
    heard_from VARCHAR(255),               -- multi-choice, options joined with ", "; see STUDENT_CHOICE_FIELDS
    heard_from_other VARCHAR(255),         -- free text when heard_from = "อื่นๆ" (same for the *_other below)
    student_type VARCHAR(100),             -- new / returning student (choice)
    student_type_other VARCHAR(255),
    previous_student_no VARCHAR(20),       -- returning students' old ID, optional
    reference_person VARCHAR(255),         -- referring friend: name + phone
    study_reason TEXT,
    zoom_skill VARCHAR(50),                -- can use ZOOM? (choice)
    zoom_skill_other VARCHAR(255),
    joined_classroom VARCHAR(50),          -- already joined the class room? (choice)
    joined_classroom_other VARCHAR(255),
    -- province .. joined_classroom_other were added by migrations/2026-10-registration-fields.sql
    -- and are NULL for students registered/imported before then. country, district and
    -- sub_district were added by migrations/2026-10-address-country.sql.
    batch_id INT NOT NULL REFERENCES batches(id),
    current_class_level_id INT REFERENCES class_levels(id),
    status ENUM('pending', 'approved', 'rejected') NOT NULL DEFAULT 'pending',
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Attendance
CREATE TABLE checkins (
    id INT AUTO_INCREMENT PRIMARY KEY,
    student_id INT NOT NULL REFERENCES students(id),
    session_id INT NOT NULL REFERENCES sessions(id),
    checked_in_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (student_id, session_id)        -- prevents double check-in
);

-- Promotion audit trail
CREATE TABLE promotions (
    id INT AUTO_INCREMENT PRIMARY KEY,
    student_id INT NOT NULL REFERENCES students(id),
    from_class_level_id INT REFERENCES class_levels(id),
    to_class_level_id INT NOT NULL REFERENCES class_levels(id),
    promoted_by INT NOT NULL REFERENCES admin_users(id),
    promoted_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Tracks the running count per (batch, prefix group) for student ID generation.
-- last_seq is a running COUNT (0 = none yet), not the ID's last digits: in group 2 the ID's last
-- three digits are 200 + the count (232 -> 7432), see section 5. CSV imports raise it to each
-- imported ID's count (never lower it) so generated IDs don't collide (Feature 6).
CREATE TABLE student_id_sequences (
    batch_id INT NOT NULL REFERENCES batches(id),
    prefix_group TINYINT NOT NULL,         -- 0, 1, or 2 (see section 5)
    last_seq INT NOT NULL DEFAULT 0,
    PRIMARY KEY (batch_id, prefix_group)
);

-- Admin users
CREATE TABLE admin_users (
    id INT AUTO_INCREMENT PRIMARY KEY,
    username VARCHAR(100) NOT NULL UNIQUE,
    email VARCHAR(255) NOT NULL UNIQUE,    -- OTP delivered here
    password_hash VARCHAR(255) NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Per-user feature access
CREATE TABLE admin_permissions (
    admin_user_id INT NOT NULL REFERENCES admin_users(id),
    feature TINYINT NOT NULL,              -- 0=admins, 1=classes, 2=approvals, 3=reports, 4=promotions, 6=import, 7=edit students, 9=backup (5 unused)
    PRIMARY KEY (admin_user_id, feature)
);

-- OTP codes (admin login)
CREATE TABLE otp_codes (
    id INT AUTO_INCREMENT PRIMARY KEY,
    admin_user_id INT NOT NULL REFERENCES admin_users(id),
    code_hash VARCHAR(255) NOT NULL,
    expires_at TIMESTAMP NOT NULL,
    consumed BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Rate limiting — sliding window per (form_key, identifier). Most forms are keyed by
-- client IP; admin login and OTP verification use narrower identifiers (see section 6).
CREATE TABLE rate_limit_hits (
    id INT AUTO_INCREMENT PRIMARY KEY,
    form_key VARCHAR(50) NOT NULL,         -- 'register', 'checkin', 'lookup', 'book_confirm', 'admin_login',
                                            -- 'admin_login_account', 'otp_verify', 'otp_resend'
    identifier VARCHAR(100) NOT NULL,      -- IP address, username, or pending admin ID
    hit_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    INDEX (form_key, identifier, hit_at)
);

-- Backup run log
CREATE TABLE backup_runs (
    id INT AUTO_INCREMENT PRIMARY KEY,
    file_path VARCHAR(500) NOT NULL,
    triggered_by ENUM('manual', 'scheduled') NOT NULL,
    emailed_to VARCHAR(255),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Admin-editable key/value settings, e.g. backup_recipient_email (comma-separated)
CREATE TABLE app_settings (
    setting_key VARCHAR(100) PRIMARY KEY,
    setting_value TEXT NOT NULL
);

-- ยืนยันการรับหนังสือ (section 4.4): opened per ห้องเรียน and round (รอบ) by
-- class_instances.book_confirmation_open (the current round, class_instances.book_round, is open);
-- one shipping address per student, class and round, never edited by the student afterwards
CREATE TABLE book_confirmations (
    id INT AUTO_INCREMENT PRIMARY KEY,
    student_id INT NOT NULL REFERENCES students(id),
    class_instance_id INT NOT NULL REFERENCES class_instances(id),
    round_no TINYINT UNSIGNED NOT NULL DEFAULT 1, -- class_instances.book_round when confirmed
    recipient_name VARCHAR(255) NOT NULL,
    phone VARCHAR(50) NOT NULL,
    address TEXT NOT NULL,                 -- street address; the parts below as in students
    country VARCHAR(100), province VARCHAR(100), district VARCHAR(100),
    sub_district VARCHAR(100), postal_code VARCHAR(20),
    same_as_registration BOOLEAN NOT NULL DEFAULT FALSE, -- address equals the registration one
    confirmed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_book_round (student_id, class_instance_id, round_no)
);
```

## 4. Public features

### 4.0 Home page and menu (`index.php`, `includes/public_nav.php`)
`index.php` is a notifications page. It shows one card for each thing students can do right now:
- a batch with `registration_open = TRUE`: "เปิดรับสมัครนักศึกษาใหม่", batch name, ลงทะเบียนเลย →
  `registration-form.php`;
- ห้องเรียน with `book_confirmation_open = 1`: the open classes listed by name (with "(รอบที่ N)"
  from round 2 on), ยืนยันการรับหนังสือ → `books.php`.

With neither open it redirects to `checkin.php`. While a batch has registration open, the visitor's
first view in a session (`$_SESSION['landing_seen']`) pops up the intake poster
(`assets/images/landingpage.jpg`) in a modal `<dialog>`. Clicking the poster or ลงทะเบียนเลย opens
the form; ปิด, Esc or a backdrop click closes it. Every ลงทะเบียนเลย, and the ยืนยันการรับหนังสือ
card's link, is a large blue button (`.cta-button`). Old links `/?register=1` and `/?success=1` redirect to `registration-form.php`
(with `?success=1`).

Every public page (index, registration-form, checkin, lookup, books) outputs the same menu from
`publicNav()`: ลงทะเบียน, ลงชื่อ/ตรวจสอบการเข้าเรียน, ค้นหารหัสนักศึกษา, ยืนยันการรับหนังสือ (only while
at least one ห้องเรียน has it open, `bookConfirmationOpen()`), and ผู้ดูแลระบบ.

### 4.1 Student registration (`registration-form.php`, `register.php`)
`registration-form.php` shows the form (or "ขณะนี้ปิดรับลงทะเบียน" when no batch is open) and posts
to `register.php`, the POST handler. After a successful submit, `registration-form.php?success=1`
shows the classroom QR code (`assets/images/qr-code7.jpg`) and the foundation's footer
banner. Fields: prefix
(dropdown starting on a "-- เลือกคำนำหน้า --" placeholder so the choice is explicit, incl.
"อื่นๆ (ระบุ)" free-text), name-surname, age, mailing address (below), mobile phone, LINE
name, LINE ID, how they heard about the course, new/returning student, previous student ID,
referring friend, reason for studying, can they use ZOOM, have they joined the class room. The
fields, their order and their captions mirror the course's Google Form (รุ่น 7); the four
multiple-choice questions' options and control types live in `STUDENT_CHOICE_FIELDS`
(`includes/student_validation.php`), each with an "อื่นๆ (ระบุ)" free-text option stored in a
`{field}_other` column: ทราบข่าวจากช่องทางใด is the browser's multi-select list (pick one or more; stored as
the picked options joined with ", " in option order), and นักศึกษาเก่าหรือใหม่, the ZOOM and
joined-classroom questions radio buttons (no fieldset frame). Previous student ID is
hidden (and disabled) unless นักศึกษาเก่าหรือใหม่ is the เก่า option and is discarded server-side otherwise.
Mailing address (`addressFields()` in `includes/student_form.php`): first a radio, อยู่ในประเทศไทย
(default) or อยู่ต่างประเทศ; captions are Thai only. In Thailand the student types the 5-digit
postcode, then picks จังหวัด, อำเภอ/เขต and ตำบล/แขวง from dropdowns offering only that postcode's entries
(`assets/data/thai_postcodes.json`, postcode → province → district → sub-districts, generated from the
course's geography.json plus the additions in `scripts/add_local_postcodes.php`; some postcodes span two
provinces), then types the street address last;
country is stored as ประเทศไทย. Public registration rejects a chain that isn't in the file. Abroad
the order is ที่อยู่ (street address), เมือง (→ district), รัฐ (→ province), รหัสไปรษณีย์
(letters/digits/spaces/dashes, up to 20), ประเทศ, all free text stored in the same columns (no
sub-district); street address, เมือง and ประเทศ are required, รัฐ and รหัสไปรษณีย์ optional. Each
panel has its own street-address box, so the order can differ. The admin edit only format-checks
the address parts, and the CSV import checks only the filled parts against the postcode, fixing
spelling variants (Feature 6). That way older answers without อำเภอ/ตำบล survive; a blank country there means Thailand. **Required** (marked `*`, enforced client- and server-side): everything
except previous student ID and referring friend — prefix (plus the free-text prefix when "อื่นๆ"),
name-surname, age (integer 1-120), street address, the address parts above, phone (digits/spaces/
`-`/`+`, 9-15 digits), LINE name, LINE ID, the four choices (plus their free text when "อื่นๆ"),
reason. Previous student ID, when given, is 4-10 digits. Name-surname may contain only Thai
letters/vowels/tone marks/digits, English letters, digits, spaces, and dashes (`isValidPersonName()`
in `includes/input.php`); symbols such as `/`, `*`, `&`, `.`, `฿` are rejected. The fields added for
the Google Form are required only on public registration (`validateStudentFields($raw, true)`); the
CSV import and admin edit page keep them optional because older students don't have them. On a validation error
`register.php` stashes the entered values in `$_SESSION['register_old']` and the message in
`$_SESSION['register_error']`, then redirects to `registration-form.php`, which refills the form once,
with a message naming the missing fields. The message is never put in the URL, so a crafted link
can't show arbitrary text on the site. Always targets whichever batch currently has
`registration_open = TRUE` at level `จูฬตรี`. Inserted as `status = 'pending'`. Rate-limited.
Text fields are whitespace-normalized before storage (trimmed, internal runs collapsed to one
space; see `includes/input.php`), and the same normalization is applied to the name typed at
check-in/lookup, so extra spaces never cause a name mismatch.

### 4.2 Check-in (`checkin.php`)
Menu caption "ลงชื่อ/ตรวจสอบการเข้าเรียน" — the page both records attendance and shows progress.
Student enters student ID, then name-surname (both **required**, marked `*`; the ID comes first
since students remember it more reliably than the exact registered spelling of their name), and
optionally a class (the dropdown lists only each batch's highest class level, i.e. its current
class, and only while that class isn't closed in Feature 1) and then **selects the ครั้งที่ (session) themselves** from a dropdown of that
class's sessions, shown in short Thai Buddhist Era date format (e.g. `17 ก.ย. 69`; no
auto-detection by date). Only sessions dated today or earlier (Asia/Bangkok) are listed, and the
server refuses a check-in for a future-dated session. System:
1. Verifies ID + name match an approved student, and finds their current class instance
   (`studentClassInstanceId()`, batch + current level). No class instance yet → a notice, no grid.
2. If a class is chosen (with or without a session) and it isn't the student's current class →
   error "ชั้นเรียนที่เลือกไม่ตรงกับชั้นเรียนปัจจุบันของท่าน" and **no** progress card.
3. **Check-in mode** (class and session both chosen, class matches): a closed class → error;
   if already checked in for that session → error; otherwise insert into `checkins` and
   confirm "ลงชื่อเข้าเรียนเรียบร้อยแล้ว".
4. **View-only mode** (no class chosen, or a matching class without a session): nothing is
   written; a notice explains that only progress is shown.
5. Unless the class mismatched, render the student's รหัสนักศึกษา / คำนำหน้า / ชื่อ-นามสกุล /
   ชั้นเรียน (current level name), then a grid of all
   sessions so far for their current class: green = checked in, grey = missing. ID, name and
   class are refilled after submitting.
6. `% complete = checkins / (count of sessions whose date <= the most recent past session's
   date)` — i.e. only sessions already conducted count toward the denominator, not future
   scheduled ones.
Rate-limited.

### 4.3 Student ID lookup (`lookup.php`)
Name + surname → looks up the registration in any status and shows a status-specific message
(when a name has several registrations, the most relevant wins: approved, then pending, then
rejected, newest first):
- **approved** → shows `student_no` and ระดับชั้น (current class level).
- **pending** → "คุณได้ทำการลงทะเบียนแล้ว แต่ยังไม่ได้รับการตรวจสอบจากผู้ดูแลระบบ กรุณาตรวจสอบใหม่ภายหลัง
  และขอความร่วมมือไม่ลงทะเบียนซ้ำ" (discourages duplicate registrations).
- **rejected** → "คุณไม่ได้รับการอนุมัติการลงทะเบียน ขอบคุณค่ะ".
- no match → "ไม่พบการลงทะเบียนของท่าน กรุณาทำการลงทะเบียนก่อนค่ะ".

Every result also echoes the searched name (after whitespace normalization) as
"ชื่อ-นามสกุล: …", prefixed with the registration's คำนำหน้า when one was found, so the user can
spot a typo.

### 4.4 Book shipping confirmation (`books.php`)
The course textbooks are free; students only confirm where to send them ("ยืนยันการรับหนังสือ",
never purchase wording). An admin opens it per ห้องเรียน on `admin/classes.php`
(`class_instances.book_confirmation_open`). While at least one class has it open, every public
page shows the menu link and `index.php` shows a card (section 4.0).
A class can ship books more than once, so confirmation runs in numbered rounds (รอบ):
`class_instances.book_round` is the current round (default 1), and `book_confirmation_open` means
that round is open. The admin closes a round and opens the next one (section 5).
1. Student ID + name (exact match, approved, rate-limited as `book_confirm`). The student's current
   class (`studentClassInstanceId()`) must have confirmation open; otherwise it is refused. The
   verified student, class and round are kept in `$_SESSION['book_confirm']` for the next step;
   the submit is refused if the round has changed or closed meanwhile.
2. Left: the registration address, read-only, with a "ยืนยันการรับหนังสือ" button. It reveals the
   shipping form on the right: recipient name and phone (prefilled from registration) and the same
   `addressFields()` block as registration. From round 2 on, the form instead starts from the
   student's latest earlier round of the same class (name, phone and address, still editable). "ใช้ที่อยู่เดียวกับที่ลงทะเบียน" copies the registration
   address into it (still editable).
3. Submit: validated by `validateBookShipping()` (strict postcode chain, as for registration) and
   inserted into `book_confirmations`; `same_as_registration` records whether the saved address
   equals the registration one. Once per student per ห้องเรียน and round (UNIQUE key); a student
   who already confirmed in the current round sees the saved details read-only. Corrections go
   through staff.

## 5. Admin/backend features

OTP login: 6-digit code emailed to the admin's registered email, hashed and stored in
`otp_codes` with an expiry (e.g. 5 minutes), rate-limited per account. Issuing a code retires the
account's earlier unused codes, so only the newest is valid. If the email can't be sent (the SMTP
server refuses a step), the login page shows an error instead of the OTP page, and the server's reply
goes to the PHP error log. The OTP page's ส่งรหัสยืนยันการเข้าสู่ระบบอีกครั้ง button emails a new code
(retiring the previous one) at most once every 120 seconds since the last email, and at most
3 times per 15 minutes (`otp_resend`). After OTP verification, a session is
created (with a new session ID). Every admin page checks that the account still exists and is
active and that the session hasn't been idle for more than 1 hour (`requireAdminLogin()`). It then
checks `admin_permissions` for the relevant feature number before allowing access. Logout
(ออกจากระบบ) is a CSRF-protected POST.

The dashboard (`admin/dashboard.php`) lists only the features the admin holds, as a two-column grid
of cards (one column on screens narrower than 480px), in feature-number order: 0, 1, 2, 3, 4, 6, 7, 9.
Number 5 is unused (see section 9).

### Feature 0 — Manage admin staff
`admin/admins.php`, the web equivalent of `scripts/create_admin.php`. It creates an admin user
(username, email for OTP, password ≥ 8 chars, plus the features to grant) and lists the
existing admins with their features. Each listed admin has a จัดการ link (`?edit=<id>`) that opens:
- **Reset password**: set a new password (≥ 8 chars). Any pending OTP codes for that account are
  deleted.
- **Enable/disable**: toggles `admin_users.is_active`. Login already refuses disabled accounts, and
  `requireAdminLogin()` also logs out a disabled or deleted account on its next request.
- **Delete**: removes the account with its `otp_codes` and `admin_permissions` rows. It's refused
  when the admin has `promotions` history (`promoted_by` is a NOT NULL audit trail), and the admin is
  told to disable the account instead.

Both password forms (create and reset) default to ให้ระบบสร้างรหัสผ่าน: a password generated in the
browser (`crypto.getRandomValues`, 20 characters by default, 12-50 via a slider, skipping
look-alike characters `0 O o 1 l I`) fills both password fields, with สร้างใหม่ (regenerate) and
คัดลอก (copy) buttons. Typing a password requires choosing กำหนดรหัสผ่านเอง. The server only sees
the two password fields and applies the same ≥ 8 chars check either way.

An admin can't disable or delete their own account, but can reset their own password. The acting
admin is always active and holds feature 0, so at least one admin who can manage accounts always
remains. Changing an existing admin's feature permissions isn't supported.

### Feature 1 — Class management
Three pages, รุ่น → ห้องเรียน → ตารางเรียน.

**`admin/batches.php`** (รุ่น):
- Create a batch; open/close registration (`batches.registration_open`) — only for the latest batch (highest
  `batch_no`); older batches keep their current flag and show no toggle (also enforced server-side).
- Each batch row links to its classes (จัดการห้องเรียน, with the class count).

**`admin/classes.php`** (ห้องเรียน), optionally filtered by `?batch_id=` (an unknown ID shows every class):
- Create a `class_instance` (batch + level; the filtered batch is preselected). Its start date is
  not entered here: pages show the date of its first non-cancelled session, or `—` before a
  schedule exists (`start_date` is a legacy nullable column, unused). The class table also shows
  each class's number of non-cancelled sessions and its status (เปิด / ปิดแล้ว).
- Close a class (`class_instances.is_closed`) once the batch has finished that level, or reopen it.
  Any class can be closed. A closed class is left out of the check-in dropdown, check-ins to it
  are refused server-side, and its schedule is read-only; students can still view their progress
  on `checkin.php`. The form posts the target state explicitly and the page redirects after each
  POST, so a refresh can't flip it back.
- Open or close ยืนยันการรับหนังสือ (`class_instances.book_confirmation_open`, section 4.4) for any
  class, independent of `is_closed`; posted explicitly (`book_action` = `close` / `open` /
  `open_next`) with a redirect, like closing. The column shows "รอบที่ N: เปิด/ปิด (ยืนยันแล้ว X คน)".
  A closed round can be reopened (เปิดรอบที่ N อีกครั้ง), or, once it has at least one
  confirmation, followed by a new one (เปิดรอบใหม่, `book_round + 1`, opened at once). The round
  number comes from the database, never from the form.
- The จัดการตารางเรียน link, shown only for each batch's highest class level, opens
  `admin/schedule.php?class_instance_id=` for that class.

**`admin/schedule.php`** manages one class's sessions. It opens with a summary of the รุ่น, ระดับ, start date
(first non-cancelled session) and session/cancelled counts. The current-class rule is enforced
server-side: for any other class, or a closed one, the page is read-only and POSTs are refused. Session updates are
limited to the page's own class, and every POST redirects back to the page, so a refresh can't
generate the schedule twice. An unknown class ID redirects to `classes.php`.
- Generate a recurring schedule: given number of sessions, start date, and days-of-week
  (e.g. Tue+Thu), bulk-insert `sessions` rows numbered sequentially.
- Cancel an individual session (toggle `is_cancelled`) without regenerating the whole series.
  Cancelling leaves no gap in the numbering students and admins see: every page shows ครั้งที่
  1..n over the non-cancelled sessions (`addDisplayNumbers()` in `includes/attendance.php`), while the
  stored `session_number` stays unchanged.
  Rescheduling a single session's date is not supported from the UI — regenerate/adjust via
  the schedule generator instead. Each session is shown with a weekday label and its date in
  short Thai Buddhist Era format (e.g. `17 ก.ย. 69`, via the shared `formatDateBEShort()` in
  `includes/date_helpers.php`, also used in check-in). Cancelled sessions are rendered with a
  grey row background for quick scanning.

### Feature 2 — Approve enrollment
`admin/approvals.php`. Lists `pending` students with everything they entered on the registration
form: prefix and name, batch, age, phone, LINE name and ID, the full address (street address,
ตำบล, อำเภอ, จังหวัด, postcode and country, blanks skipped), the choice answers, previous student
ID, referrer and study reason. Each has อนุมัติ (approve; an optional override box takes a manual
student ID) and ไม่อนุมัติ (reject, which sets `status = 'rejected'`). Approval sets the level to
`จูฬตรี`. Without an override, it generates `student_no` as `{batch_no}{group_digit}{seq}`,
where `seq` is **always 2 digits**. Total length is therefore 4 digits for a
single-digit batch (e.g. รุ่น 7) and 5 digits for a two-digit batch (e.g. รุ่น 10).

- `batch_no` = the batch number as-is (`7`, `10`, `23`, ...).
- `group_digit` starts at a base value per prefix:
  - `0` = พระ
  - `1` = สิกขมานา / สามเณร / สามเณรี / แม่ชี
  - `2` = นาย / นาง / นางสาว / **อื่นๆ** (these four share one running count)
- Compute from `student_id_sequences.last_seq` (a running **count**, 0-based, per
  batch+group), with `n = last_seq + 1`:
  - Groups `0` and `1`: `{group_digit}` followed by `n` zero-padded to 2 digits (`01`-`99`).
  - Group `2`: `{group_digit}{seq}` together are the number `200 + n` (`201`-`999`).

**Overflow / rollover:** the นาย/นาง/นางสาว/อื่นๆ group counts straight on past 99 students in a
batch, so `group_digit` goes from `2` to `3`, then `4`, `5`, ... up to `9` (e.g. รุ่น 7:
`7201`...`7299`, `7300`...`7399`, `7400`...). Only `7200` is never used. This is safe because
digits `3`-`9` are otherwise unused. The พระ (`0`) and สิกขมานา group (`1`) groups do **not** have a defined
rollover — incrementing their digit would collide with the next real group's namespace — so
if either ever exceeds 99 students in a single batch, the admin must manually assign IDs
beyond that point (already supported via override + the `UNIQUE` constraint on
`student_no`). In practice this is expected only for the นาย/นาง/นางสาว/อื่นๆ group.

### Feature 3 — Reports
Restricted to admins with feature 3 permission (`admin/reports.php`). A toggle at the top
switches between three views (`?view=approved|rejected|books`, default `approved`):

**นักศึกษาที่อนุมัติแล้ว (approved)** — attendance report for either a single selected student or
all approved students at once:
- **Single student** — the same per-session grid and % complete shown after check-in
  (`includes/attendance.php`'s `getAttendanceSummary()`, reused as-is), plus the student's
  prefix, batch and level.
- **All students** (default) — one row per approved student: รหัสนักศึกษา, คำนำหน้า,
  ชื่อ-นามสกุล, รุ่น, ระดับชั้น, completed/conducted counts and % complete against their own
  current class instance; students whose level has no `class_instance` yet (schedule not
  generated) show `-`. Sorted by รหัสนักศึกษา ascending by default (numeric-aware: by length,
  then value, so `7201 < 10101`); every column header is clickable to toggle ascending/descending
  (`?sort=…&dir=asc|desc`, whitelisted). Stored columns sort in SQL; the computed attendance
  columns sort in PHP. The student dropdown uses the same order. Each name links to that
  student's single view, which links back to the list with the same filters and sort.
- **ห้องเรียน detail** (`?class_instance_id=`, any class incl. closed ones) — a matrix of one row
  per student and one column per non-cancelled session (ครั้งที่ + BE date): green box = checked
  in, grey = held but missed, blank = not held yet, then completed/conducted and % (the same
  `getAttendanceSummary()` numbers, computed for that class). The rows are every approved student of the
  class's batch whose current level is at or past the class's level, so a finished class can still
  be reported after promotions. The ห้องเรียน filter overrides รุ่น and ignores ระดับชั้น.
  Its CSV export is the same matrix (`✓` / `-` / blank) under a รุ่น/ระดับชั้น line.

**ผู้สมัครที่ไม่ได้รับการอนุมัติ (rejected)** — every `status = 'rejected'` registration with
คำนำหน้า, ชื่อ-นามสกุล, รุ่น, อายุ, เบอร์โทรศัพท์, Line ID, ชื่อไลน์, ผู้แนะนำ, ประเทศ, จังหวัด,
อำเภอ/เขต, ตำบล/แขวง, รหัสไปรษณีย์, the choice answers, รหัสนักศึกษาเดิม, เหตุผลที่มาเรียน and
วันที่สมัคร (BE short date). Sortable by prefix/name/batch/date, newest first by default. Rejected rows have no
`student_no` or `current_class_level_id`, so this view queries without the `class_levels` join.

**ยืนยันการรับหนังสือ (books)** — stays available after confirmation is closed:
- **Summary** (default): one row per ห้องเรียน and round (รอบ) that is open or has any
  confirmation, with เปิด/ปิด, ยืนยันแล้ว, ยังไม่ยืนยัน, นักศึกษาในห้อง (approved students of the
  batch whose current level is the class's, plus those who confirmed in that round and were
  promoted since) and %. Each class links to its detail (every round), each round to that round
  only (`&round=`).
- **ห้องเรียน detail** (`?class_instance_id=`, optional `&round=`): the confirmations, newest round
  first, then by student ID — round, student ID, prefix, registered name, recipient name and phone, address, ตำบล, อำเภอ, จังหวัด, postcode,
  country, ใช้ที่อยู่ที่ลงทะเบียน, confirmed date.
- **Single student** (`?student_id=`): each of the student's classes and rounds in that set
  (rounds confirmed, plus an open round not yet confirmed), with its shipping details or ยังไม่ยืนยัน.
- The CSV is the shipping list for the shipping staff (the detail columns plus รุ่น and ห้องเรียน)
  for the chosen class, the chosen student, or every class in the summary.
- All four filters apply. ระดับชั้น narrows the summary and the shipping list by the class's
  level, and the student dropdown by current level, as in the approved view.

**Filters** — a รุ่น dropdown (every view), a ระดับชั้น dropdown (current level; approved and
books views) and a ห้องเรียน dropdown (approved and books views), `?batch_id=` / `?level_id=` /
`?class_instance_id=`, default all. They narrow the summary table, the student dropdown and the
CSV export, and are kept across sorting and view switching (ระดับชั้น and ห้องเรียน are dropped on
the rejected view). Changing a filter resets the student selection to all students; changing รุ่น
or ระดับชั้น also clears ห้องเรียน.

Every view can be exported to CSV (`?export=csv`, carrying the current view, filters, sort and student
selection) — session-by-session for a single student, the per-session matrix for a chosen
ห้องเรียน, the summary table for all students, or the rejected list. UTF-8 BOM-prefixed so Thai text renders correctly in Excel. Data rows go through
`csvSafe()` (`includes/input.php`), which prefixes `'` to any value starting with `= + - @`, so
applicant free text can't run as a spreadsheet formula.

Known limitation: MySQL's collation doesn't apply Thai leading-vowel ordering (e.g. แม่ชี sorts
after สามเณร instead of by its consonant ม). Proper Thai collation would need PHP's `intl`
extension, which the staging VM doesn't have.

### Feature 4 — Promotion
Restricted to admins with feature 4 permission. Select approved students who passed the
exam and advance `current_class_level_id` to the next level per the fixed progression order
in `class_levels.sort_order`; every promotion is logged in `promotions`.

### Feature 6 — Import students from CSV
`admin/import_students.php`. Upload a CSV (≤ 2 MB, header row first; a template is downloadable
via `?template=1`) with the registration-form columns plus student ID, read **by position** in
this order (`IMPORT_COLUMNS` in `admin/import_students.php`): รหัสนักศึกษา, คำนำหน้า, ระบุคำนำหน้า,
ชื่อ-นามสกุล, อายุ, ที่อยู่, เบอร์โทรศัพท์, Line ID, ผู้แนะนำ, then the optional later additions
จังหวัด, รหัสไปรษณีย์, ชื่อไลน์, ทราบข่าวจากช่องทางใด, นักศึกษาเก่าหรือใหม่, รหัสนักศึกษาเดิม,
เหตุผลที่มาเรียน, ใช้ ZOOM เป็นหรือไม่, เข้าห้องเรียนแล้วหรือยัง, ประเทศ, อำเภอ/เขต, ตำบล/แขวง.
New columns are only ever appended, so files made from an older, shorter template still import.
A choice column holds one of its options or free text (stored as อื่นๆ + that text);
ทราบข่าวจากช่องทางใด may list several options separated by commas. A blank ประเทศ means Thailand
(stored as ประเทศไทย). Thai address parts are matched against the postcode data (see below).
UTF-8 (with or without BOM) and Windows-874 files are both accepted.
- Imported students are inserted directly as `approved` with the student ID from the file — no
  approval step.
- The **batch** comes from the student ID: every digit except the last 3 (the group digit and
  2-digit sequence, section 5). Batches are **not** created by the import: if any row's batch
  doesn't exist yet, the whole file is refused (nothing imported) with "แฟ้มข้อมูลปรากฎรุ่นนักศึกษาที่ยังไม่มีในระบบ
  กรุณาทำการสร้างรุ่นของนักศึกษาในระบบเสียก่อน" plus the missing batch numbers; the admin creates
  them in Feature 1 and re-uploads.
- The **starting class level** is chosen by the admin on the import screen and applies to every
  student in that upload.
- Rows are validated with the same rules as registration (section 4.1). A row is **skipped**, and
  listed with its row number and reason, if it fails validation, its student ID already exists (in
  the DB or earlier in the file), or its name already belongs to an approved/pending student.
  Valid rows are still imported.
- A Thai address with a postcode is checked against the postcode data (`matchThaiPostcodeAddress()`):
  - Each filled จังหวัด/อำเภอ/ตำบล must belong to that postcode, otherwise the row is skipped with
    the reason.
  - Variant spellings are stored with the data's spelling (`thaiAddressKey()`: กรุงเทพฯ/กทม →
    กรุงเทพมหานคร, จ./อ./ต./อำเภอ/เขต/ตำบล/แขวง prefixes and spaces ignored), and a blank part is
    filled in when the postcode allows only one.
  - The page lists these corrections after the import.
  - Blank parts are allowed, so older files without อำเภอ/ตำบล still import.
  - Students imported before this check are fixed with `scripts/normalize_addresses.php`, which
    does a dry run unless given `--apply`. Otherwise their registration address fails `books.php`'s
    strict check, as it did with กรุงเทพฯ.
- Each imported ID raises `student_id_sequences.last_seq` for its batch + group (inverting the
  section 5 digit math, `noteImportedStudentNo()`), so later auto-generated IDs don't collide.

### Feature 7 — Edit student details
`admin/students.php`. The admin enters a student ID **and** full name (both must match exactly),
then can edit every registration-form field (prefix, name, age, the address block of section 4.1,
phone, LINE name and ID, the choice questions, previous student ID, referrer and study reason) with
the same validation as registration. The Google-Form questions are optional here and the address is
only format-checked, so older students who lack them can still be saved. The address block opens on
the student's stored residence (blank or ประเทศไทย country means Thailand) and keeps a stored
จังหวัด/อำเภอ/ตำบล that isn't in the postcode list. Student ID, batch, level and status are not
editable here. A new name may not clash
with another approved/pending student, because check-in and lookup match on exact name.

### Feature 9 — Backup
Manual "สำรองข้อมูลตอนนี้" (backup now) action plus a scheduled job (Windows Task Scheduler / cron calling
`cron/backup.php`) that dumps the database to a timestamped, gzip-compressed `.sql.gz` file on
the server and emails it as an attachment to each backup recipient. Recipients are edited on the
backup page (comma-separated, each validated as an email) and stored in
`app_settings.backup_recipient_email`; until saved, `config.local.php['backup']['recipient_email']`
is used. The backup directory is configured in `config.local.php`; the schedule lives in the
cron/Task Scheduler entry. Restore with `gunzip -c <file>.sql.gz | mysql <db name>`.

## 6. Security

- **Rate limiting**, thresholds read from `config.local.php['rate_limit']`, sliding window per
  `(form_key, identifier)`:
  - `register`, `checkin`, `lookup`, `book_confirm` — keyed by client IP.
  - `admin_login` — keyed by client IP, catches one source spraying many accounts.
  - `admin_login_account` — keyed by username, catches one account attacked from many IPs
    (a purely IP-based limit can't stop a distributed brute force against a single account).
  - `otp_verify` — keyed by the pending admin ID, caps guesses against a valid login's OTP
    code independent of source IP.
  - `otp_resend` — keyed by the pending admin ID, caps the OTP page's resend button (on top of
    its fixed 120-second wait between emails).
- Passwords hashed with `password_hash()` (bcrypt). OTP codes are hashed at rest, single-use and
  short-lived, and only the newest code per account is valid.
- **Injection and XSS**: all queries that take input are prepared statements (`bind_param`). The only
  concatenated SQL is `(int)` casts, whitelisted sort keys/directions, or constant table names.
  All user data is output through `htmlspecialchars()`.
- **CSRF**: every POST handler calls `verifyCsrf()` (per-session 32-byte token, `hash_equals`),
  including logout.
- **Sessions**: the cookie is `HttpOnly`, `SameSite=Lax` and `Secure` over HTTPS, with
  `session.use_strict_mode` (`ensureSessionStarted()`). The session ID is regenerated at admin login.
  Admin sessions expire after `ADMIN_IDLE_TIMEOUT_SECONDS` (1 hour) idle.
- **CSV exports**: `csvSafe()` neutralises formula-leading values (CSV/Excel injection).
- **Mail**: the SMTP client aborts instead of authenticating if STARTTLS fails.
- **Deployment**: the web server serves an allowlist (`/`, the six public `.php` entry points,
  `/admin/*.php`, `/assets/`), through the repo's `.htaccess` in production (shared hosting) and the
  nginx site config on the staging VM, and returns 404 for everything else, so config (incl. `.bak` copies),
  `includes/`, `cron/`, `scripts/`, `migrations/`, `backups/`, `logs/`, `.git` and the docs are
  unreachable. An earlier deny-list config missed `backups/`, so backups were downloadable by exact
  file name. Access logs showed no outside download before the switch (October 2026). `cron/` and
  `scripts/` also refuse non-CLI execution. See README "Deploying".
- Admin accounts: a disabled or deleted account is rejected at login and also logged out on
  its next request (`requireAdminLogin()` re-checks `is_active`). Resetting a password deletes the
  account's pending OTP codes. An admin can't disable or delete their own account, so at least one
  active admin with feature 0 always remains.
- Attribution: only promotions record the acting admin (`promotions.promoted_by`).
  `backup_runs.triggered_by` records manual vs. scheduled, not who. Approvals, schedule changes,
  CSV imports, student edits and admin-account changes aren't attributed. Worth adding an audit log
  if the project grows.

## 7. Folder structure

```
/
├── .htaccess            -> web server allowlist + security headers for Apache/LiteSpeed (production)
├── config.local.php.example
├── config.php
├── schema.sql           -> full schema for a fresh install (includes every migration)
├── migrations/          -> one-off ALTERs for existing databases, applied once in name order
├── index.php            -> notifications (registration / book confirmation open), else -> checkin.php
├── registration-form.php -> registration form + success/QR screen
├── register.php         -> registration POST handler (validation, insert as pending)
├── checkin.php          -> check-in / view attendance progress
├── lookup.php           -> student ID + registration status lookup
├── books.php            -> ยืนยันการรับหนังสือ (book shipping address, once per student per ห้องเรียน and round)
├── includes/
│   ├── db.php
│   ├── auth.php            (admin session + permission checks)
│   ├── csrf.php
│   ├── otp.php
│   ├── rate_limit.php
│   ├── mailer.php          (minimal SMTP client)
│   ├── student_id.php      (generateStudentNo(), noteImportedStudentNo(), see section 5)
│   ├── attendance.php      (getAttendanceSummary(), see section 4.2)
│   ├── backup.php          (runBackup())
│   ├── input.php           (whitespace cleanup + name validation for user input)
│   ├── student_validation.php (validateStudentFields(), shared by register/import/edit)
│   ├── student_form.php    (studentChoiceField(), addressFields() + their scripts)
│   ├── student_helpers.php (studentPrefix(), formatAddressLines(), studentClassInstanceId())
│   ├── public_nav.php      (publicNav(), bookConfirmationOpen(): the public pages' menu)
│   └── date_helpers.php    (formatDateBEShort())
├── scripts/
│   ├── create_admin.php
│   ├── normalize_whitespace.php  (one-off cleanup of rows stored before input.php)
│   ├── normalize_addresses.php   (one-off: จังหวัด/อำเภอ/ตำบล to the postcode data's spelling)
│   └── add_local_postcodes.php   (local additions to thai_postcodes.json)
├── admin/
│   ├── login.php
│   ├── verify_otp.php
│   ├── logout.php          (POST only)
│   ├── dashboard.php
│   ├── admins.php         (feature 0)
│   ├── batches.php        (feature 1, รุ่น)
│   ├── classes.php        (feature 1, ห้องเรียน)
│   ├── schedule.php       (feature 1, sessions of one class instance)
│   ├── approvals.php      (feature 2)
│   ├── reports.php        (feature 3)
│   ├── promotions.php     (feature 4)
│   ├── import_students.php (feature 6)
│   ├── students.php       (feature 7)
│   └── backup.php         (feature 9)
├── cron/
│   ├── backup.php
│   └── clear_expired_otp.php
└── assets/
    ├── style.css           (linked as style.css?v=<mtime> via styleSheetHref(), includes/db.php)
    ├── data/
    │   └── thai_postcodes.json (postcode → จังหวัด → อำเภอ → ตำบล, for the registration address)
    └── images/             (landingpage.jpg intake poster, qr-code7.jpg classroom QR, bottom_banner.jpg)
```

## 8. Confirmed decisions

1. **OTP delivery** — email.
2. **Student ID for batch_no ≥ 10** — sequence stays 2 digits; total length is
   4 digits for a single-digit batch, 5 for a two-digit batch (e.g. รุ่น 10 พระ → `10001`).
3. **"อื่นๆ" prefix group** — group digit `2`, same running count as นาย/นาง/นางสาว (e.g.
   `72xx`), with rollover to `73xx`, `74xx`, `75xx`, ... once a batch passes 99 in that
   group (`7299` is followed by `7300`). See section 5.
4. **Check-in session selection** — the attendee selects the Class and Session ID themselves
   (dropdowns); the system does not auto-detect "today's session".
5. **Recurring schedule** — generating a schedule (e.g. every Mon & Thu) produces a concrete
   date for every session number; % complete is based on sessions up to the most recent
   past session's date, not a fixed "today" cutoff.
6. **Date display** — dates shown to users (class start dates — a class's first non-cancelled session — and session dates/dropdowns) are
   formatted as a short Thai Buddhist Era date, e.g. `17 ก.ย. 69` (day, abbreviated Thai
   month, 2-digit BE year — Gregorian year + 543), with a weekday label where relevant.
   Underlying storage stays Gregorian ISO (`DATE` columns); conversion only happens at
   display time (`formatDateBEShort()` in `includes/date_helpers.php`).
7. **Home page** — `index.php` is a notifications page (registration open, book confirmation
   open) and redirects to `checkin.php` when there's nothing to announce. The registration form
   lives on its own page, `registration-form.php`, rather than being shown on first load.

## 9. Resolved decisions since initial design

- **Rate limiting on the lookup form** — the original requirement doc only named register
  and check-in explicitly; `lookup.php` is rate-limited the same way (`form_key = 'lookup'`),
  since it's also public and unauthenticated.
- **Expired OTP cleanup** — `cron/clear_expired_otp.php` purges expired `otp_codes` rows on a
  schedule (hourly in production), keeping the table small.
- **Per-account rate limiting on admin login and OTP verification** — the original design only
  called for rate limiting "per IP per time window" (section 6). In practice a single IP-based
  bucket on `admin/login.php` doesn't stop a botnet spreading guesses across many IPs at one
  account, and `admin/verify_otp.php` had no throttle at all, so a stolen/guessed password
  could be paired with unlimited OTP brute-forcing. Added two more buckets: `admin_login_account`
  (keyed by username) and `otp_verify` (keyed by the pending admin ID) — see section 6.
- **Feature 3 — Reports, added after initial design** — a new admin feature for attendance
  reporting (`admin/reports.php`), inserted at number 3. This pushed the original Feature 3
  (Promotion) to 4 and Feature 4 (Backup) to 5 — see section 5. Existing `admin_permissions`
  rows for those two features must be renumbered (4→5, then 3→4, in that order to avoid a
  primary-key collision on admins who already hold both) when deploying this change to an
  existing database; a fresh `schema.sql` install is unaffected since it seeds no permission
  rows itself.
- **Thai UI; light-blue public / orange admin theme** — every user-facing caption, message, CSV header and email is
  in Thai (`lang="th"`, Sarabun font). The ผู้ดูแลระบบ link on public pages sits apart at the right
  of the menu on an orange background (matching the admin theme); ออกจากระบบ on admin pages sits at the right in red.
  Admin pages (`<body class="admin">`) use an orange theme so staff can tell at a glance that
  they're in the backend.
- **Features 0, 6 and 7 added after initial design** — manage admins, CSV import and edit student. On an
  existing database, grant them to current admins with the one-off SQL in README.md.
- **Backup moved from feature 5 to feature 9** — feature 5 is now unused. On an existing database
  run `UPDATE admin_permissions SET feature = 9 WHERE feature = 5;` (no collision, since 9 was
  unused before).
- **Book shipping confirmation (November 2026)** — added after the initial design (section 4.4).
  - Opened per ห้องเรียน rather than per batch, because each level has its own books.
  - Once per student per class, enforced by a UNIQUE key; corrections go through staff.
  - Rounds (`migrations/2026-11-book-rounds.sql`): a class may ship more than once, so the UNIQUE
    key became (student, class, round). Existing confirmations are round 1. No empty rounds: a new
    round can only follow one with at least one confirmation.
  - The books are free, so no wording mentions buying or ordering.
- **CSV import checks addresses against the postcode data (November 2026)** — student 6412 was
  imported with จังหวัด กรุงเทพฯ, so the registration address they copied on `books.php` failed
  the strict chain check (the data says กรุงเทพมหานคร).
  - The import now matches each filled จังหวัด/อำเภอ/ตำบล to the postcode, rewrites variant
    spellings to the data's and skips rows that don't fit.
  - Blank parts stay allowed for older files.
  - `scripts/normalize_addresses.php` fixed rows imported earlier.
- **Local postcode additions (December 2026)** — geography.json lacks some valid postcodes, and public
  registration rejects any combination that isn't in the postcode data.
  - Additions (some on request, most from Thailand Post's list of May 2561) sit next to the existing
    postcodes, so both are accepted. หมู่ isn't checked, so a ตำบล split between two postcodes accepts
    either one.
  - They are kept in `scripts/add_local_postcodes.php`, which re-applies them after the JSON is
    regenerated. README.md lists the 9 ตำบล left out on purpose.
- **Student IDs ending in 00 (December 2026)** — the นาย/นาง/นางสาว/อื่นๆ group used to skip them
  (`7299` → `7301`). It now counts straight on (`7299` → `7300`, `7399` → `7400`).
  - Groups `0` and `1` still use `01`-`99`: `7100` and `7200` would fall in the next group's range.
  - `last_seq` values up to 99 mean the same under both rules, but higher group `2` values don't.
    รุ่น 7, the only batch affected, had its students after `7299` deleted, its counter set back
    to 99 and those students renumbered and re-imported, so there is no migration.
  - Restoring a backup from before the change needs its counters converted: see README "Deploying".
- **Two-column dashboard** — the admin dashboard's feature cards are a fixed two-column grid
  (one column on phones) instead of an auto-fill grid.
- **Admin account management** — Feature 0 originally only created admins. It now also resets
  passwords, enables/disables accounts and deletes them (Feature 0, section 5). Deletion is refused
  for admins with promotion history, so disabling is the normal way to retire an account.
- **Whitespace normalization** — all free-text input is trimmed and internal whitespace (incl.
  non-breaking and zero-width spaces from Thai keyboards) collapsed, because check-in and lookup
  match `full_name` by exact equality. `scripts/normalize_whitespace.php` cleaned rows stored
  before this rule (it found none to change in production).
- **Stricter registration validation** — required fields expanded to prefix, name, age, address
  and phone, with format rules for age, phone and name (section 4.1).
- **Lookup shows registration status** — originally approved-only; now also tells pending and
  rejected applicants their status, to discourage duplicate registrations (section 4.3).
- **Check-in doubles as a progress view** — class and session became optional; leaving either
  out shows progress without recording attendance (section 4.2).
- **Rejected applicants in reports** — added as a second report view (section 5, Feature 3).
- **Only the current class is offered** — the check-in class dropdown lists only each batch's
  highest class level (and, since 2026-11, only while it isn't closed), and in Feature 1 the จัดการตารางเรียน link appears only for that level (and `admin/schedule.php`
  refuses changes to any other class).
  Registration can be opened/closed only for the latest batch (enforced server-side too).
- **No check-in to future sessions; Asia/Bangkok time** — check-in used to accept any session,
  including future ones, which progress ignores (it counts only sessions already conducted), so
  students saw 0 / 0 despite having check-ins. The session dropdown now lists only sessions dated
  today or earlier, the server refuses future ones, and PHP's timezone is `Asia/Bangkok`
  (set in `includes/db.php`) so "today" rolls over at Thai midnight rather than 07:00 UTC.
- **Lookup shows ระดับชั้น** — an approved match also shows the student's current level.
- **CSV import no longer creates batches** — a file referencing a missing batch is refused
  whole, so batches are only ever created deliberately in Feature 1.
- **Report filters** — รุ่น and ระดับชั้น filters on the reports page (section 5, Feature 3).
- **Backups compressed and emailed** — backups are `.sql.gz` and attached to the email; the
  recipients (several allowed) are edited on the backup page and stored in the new
  `app_settings` table. On an existing database, create it with the one-off SQL in README.md.
- **Intake poster on the home page** — while registration is open, the first visit in a
  session pops up the intake poster (section 4.0), and the success page shows the classroom QR code
  (section 4.1).
- **Security review hardening (2026-10)** — a code review found no SQL injection or XSS. It
  added: CSV formula neutralisation in report exports, registration errors carried in the session
  instead of `?error=` (which allowed crafted messages), hardened session cookies plus a 1-hour
  admin idle timeout, POST-only logout, retiring older OTP codes when a new one is issued, and
  STARTTLS fail-closed in the mailer (section 6). Deferred: ending other sessions when an admin's
  password is reset (needs a schema change), and encrypting emailed backups.
- **Registration form mirrors the Google Form (รุ่น 7)** — added LINE name, the four choice
  questions with "อื่นๆ (ระบุ)" free text, previous student ID and study reason
  (`migrations/2026-10-registration-fields.sql`). They're required on public registration only, so
  older and imported students stay valid. ทราบข่าวจากช่องทางใด later became a multi-select
  (`migrations/2026-10-heard-from-multi.sql`). นักศึกษาเก่าหรือใหม่ went from a dropdown to radio buttons.
- **Address by postcode, or abroad (2026-10)** — the province dropdown (77 provinces +
  อยู่ต่างประเทศ) was replaced by the address block in section 4.1: a Thailand/abroad choice,
  postcode-driven จังหวัด/อำเภอ/ตำบล dropdowns checked server-side, and free text abroad. New
  columns country, district and sub_district, with postal_code widened to 20 characters
  (`migrations/2026-10-address-country.sql`). That migration set country = ประเทศไทย on rows with
  a Thai province and cleared the old อยู่ต่างประเทศ province value. Captions are Thai only.
- **Generated admin passwords** — admin create/reset forms default to a browser-generated
  password (Feature 0, section 5) instead of asking the admin to invent one.
- **Schedule on its own page (2026-11)** — schedule management moved out of `admin/classes.php`
  into `admin/schedule.php` (Feature 1, section 5). Generating no longer loses sight of the
  schedule, a refresh can't duplicate it, and the current-class rule is checked server-side.
- **Class start date comes from the schedule (2026-11)** — creating a class instance no longer
  asks for a start date, which duplicated the schedule's own start date and could disagree with
  it. Pages show the first non-cancelled session's date instead. `class_instances.start_date`
  became nullable and unused (`migrations/2026-11-class-start-date-optional.sql`).
- **Prominent ลงทะเบียนเลย button (2026-11)** — the home page's ลงทะเบียนเลย link and the poster's
  button became a large blue `.cta-button` (section 4.0).
- **รุ่น → ห้องเรียน → ตารางเรียน, closing a class (2026-11)** — class management split into three
  pages: batches moved to `admin/batches.php`, and `admin/classes.php` now holds only class
  instances (Feature 1, section 5). A class can be closed once its level is finished, which stops
  check-ins and freezes its schedule (`migrations/2026-11-class-closed.sql`).
- **Per-session attendance by ห้องเรียน (2026-11)** — reports gained a ห้องเรียน filter with an
  on-screen check-in matrix and a matching CSV, and clickable student names (Feature 3).
- **ยืนยันการรับหนังสือ in rounds (2026-11)** — a ห้องเรียน may ship books more than once, so
  confirmation runs in numbered rounds (`class_instances.book_round`, `book_confirmations.round_no`,
  `migrations/2026-11-book-rounds.sql`). The admin opens the next round on `admin/classes.php`; from
  round 2 on the student's form starts from their previous round; reports count per class and
  round (sections 4.4, 5).
- **Versioned stylesheet URL (2026-11)** — the server sends no `Cache-Control` for `/assets/`, and
  iOS Safari kept an old `style.css` (the ยืนยันการรับหนังสือ button showed as a plain link). Every
  page now links `style.css?v=<file mtime>` through `styleSheetHref()`, so each CSS change is fetched
  fresh.
- **Full level titles (2026-11)** — `class_levels.name` became the full title with the short name in
  brackets (e.g. `มัชฌิมอาภิธรรมิกะตรี (มัชฌิมตรี)`), shown on every page and CSV. Data-only change,
  keyed by `sort_order` (`migrations/2026-11-class-level-full-names.sql`).
- **Notifications home page and shared menu (2026-11)** — the registration form moved from
  `index.php` to `registration-form.php`. `index.php` became a notifications page (registration
  open, book confirmation open) that redirects to `checkin.php` when nothing is open, and the
  ยืนยันการรับหนังสือ menu link moved into `publicNav()` on every public page (section 4.0).
- **Visible OTP email failures and resend (2026-11)** — `includes/mailer.php` checks and logs each
  SMTP step, the login page reports a failed OTP email, and the OTP page has a resend button with a
  120-second wait and the `otp_resend` limit (section 5). Prompted by Outlook soft-bouncing OTP mail
  from a sender domain without a DMARC record.
- **Domain and sender are configuration (2026-12)** — no code names the site's domain or the mail
  sender (`mail.from_email` in `config.local.php`), so the production site has moved domains twice
  without a code change. A move takes only the panel's domain switch, `chmod 600 config.local.php`,
  re-created cron jobs and, if needed, a new validated sender (README, shared hosting steps 5-7).
