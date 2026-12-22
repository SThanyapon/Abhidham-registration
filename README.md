# Abhidham Registration

A PHP + MySQL classroom management system for the Abhidhamma course: public
registration/check-in/student-ID lookup, plus an OTP-protected admin backend for
managing admin accounts, classes, approvals, reports, promotions, CSV student imports, student
details, and backups. See `DESIGN.md` for the full data model and feature design derived from the
original requirements.

## Requirements

- PHP 8.0+ (the codebase uses `match` expressions and typed properties). Production
  and staging run PHP 8.5. On a public server, use at least 8.5.12 / 8.4.27 / 8.3.36 / 8.2.35. Older releases
  are open to the PHP2Shell remote code execution bugs (CVE-2026-109618, CVE-2026-109619), and
  PHP 8.1 and older get no fix.
- MySQL/MariaDB with the `mysqli` extension.
- PHP extensions `mbstring`, `zlib` (gzip backups) and `openssl` (SMTP over TLS/SSL).
- The `iconv` extension (bundled with most PHP builds) for importing CSV files saved in Windows-874
  (Thai Excel's default); UTF-8 CSVs don't need it.
- An SMTP account for sending admin OTP codes and backup emails. Admin login can't work without it.

## Local setup (development)

1. Copy `config.local.php.example` to `config.local.php` and fill in your MySQL
   and SMTP (email) credentials. `config.local.php` is gitignored so secrets never
   get committed. The other keys (`rate_limit`, `otp.ttl_seconds`, `backup.directory`,
   `backup.recipient_email`) have working defaults.
2. Import the schema (creates the `abhidham_registration` database and seeds the 9 class levels;
   it already includes every file in `migrations/`, so don't apply those to a fresh install):
   ```
   mysql -u root -p < schema.sql
   ```
3. Create your first admin user:
   ```
   php scripts/create_admin.php <username> <email> <password> 0,1,2,3,4,6,7,9
   ```
   Feature numbers: 0=manage admins, 1=batches/classes/schedule, 2=approvals, 3=reports, 4=promotions, 6=CSV import,
   7=edit student, 9=backup (defaults to all 8; 5 is unused). After that, more admin staff can be added
   from `/admin/admins.php` (feature 0).
4. Run a local PHP server:
   ```
   php -S localhost:8000
   ```
5. Open `http://localhost:8000`:
   - `/` — notifications page: a card for each thing open right now (a batch's registration →
     "ลงทะเบียนเลย"; ห้องเรียน with book confirmation open → "ยืนยันการรับหนังสือ"). With nothing
     open it redirects to `/checkin.php`. While a batch's registration is open, the first visit in
     a browser session pops up the intake poster (`assets/images/landingpage.jpg`).
   - `/registration-form.php` — the registration form (the "ลงทะเบียน" menu link and every
     "ลงทะเบียนเลย" button; old `/?register=1` links redirect here). In Thailand the address starts
     with the postcode, which narrows the จังหวัด/อำเภอ/ตำบล dropdowns; abroad it's free text. It
     posts to `register.php`; after submitting, the page shows the classroom QR code
     (`assets/images/qr-code7.jpg`). Replace the poster and QR images for a new intake.
   - `/checkin.php` — "ลงชื่อ/ตรวจสอบการเข้าเรียน": student ID + name, then pick a class (each
     batch's current, highest class, while it isn't closed) and a session dated today or earlier
     to check in, or leave them blank to just view attendance progress. The result card shows the
     student's current ชั้นเรียน; picking a class that isn't theirs is refused with no progress shown
   - `/lookup.php` — find a student ID (and current ระดับชั้น) by name; also tells
     pending/rejected applicants their registration status
   - `/books.php` — "ยืนยันการรับหนังสือ" (menu link on every public page, shown only while a ห้องเรียน has
     it open on `admin/classes.php`): student ID + name, then the registration address on the left and,
     after "ยืนยันการรับหนังสือ", a shipping form on the right (recipient name, phone, address;
     "ใช้ที่อยู่เดียวกับที่ลงทะเบียน" copies the registration address). Once per student per ห้องเรียน
     and round (รอบ); from round 2 on the form starts from the student's previous round
   - `/admin/login.php` — admin backend (username/password, then an emailed OTP code;
     the OTP page can resend it, at most every 2 minutes). The
     dashboard shows, in two columns, only the features the admin has been granted:

     | # | Page | Feature |
     |---|------|---------|
     | 0 | `admin/admins.php` | Manage admins: create, reset password, enable/disable, delete |
     | 1 | `admin/batches.php`, `admin/classes.php`, `admin/schedule.php` | Batches; class instances (open/close, open/close ยืนยันการรับหนังสือ); session schedule per class |
     | 2 | `admin/approvals.php` | Approve/reject registrations (assigns student IDs) |
     | 3 | `admin/reports.php` | Attendance and rejected-applicant reports, filter by รุ่น/ระดับชั้น, per-session check-in matrix by ห้องเรียน, book-confirmation counts and shipping list, CSV export |
     | 4 | `admin/promotions.php` | Promote students to the next level |
     | 6 | `admin/import_students.php` | Import already-approved students from CSV (their batches must exist) |
     | 7 | `admin/students.php` | Edit one student's details (by student ID + name) |
     | 9 | `admin/backup.php` | Back up the database now, set backup email recipients, view backup history |

     Admin pages use an orange theme; public pages are light blue.

The UI is entirely in Thai and loads the Sarabun font from Google Fonts (falls back to the system
font when offline).

The session cookie is marked `Secure` only over HTTPS, so login works on plain
`http://localhost` too.

## Production installation (Linux, nginx + PHP-FPM)

The steps below match the current **staging** VM (Ubuntu, nginx, PHP-FPM, MySQL, app at
`/opt/abhidham`), which was production until October 2026, and suit any Linux server. Production now
runs on shared hosting (next section). Substitute your own domain, paths and PHP version.

1. **Packages**: nginx, MySQL server, `php-fpm` and `php-mysql php-mbstring` (zlib, openssl and
   iconv are built in on Ubuntu's PHP), git, and certbot with its nginx plugin. Install only one
   PHP version, and remove any other `phpX.Y-*`/`libapache2-mod-php*` packages and Apache. An idle
   second PHP-FPM still has to be patched.
2. **Code**: clone the repo to `/opt/abhidham`, owned by `www-data` and closed to other users:
   ```
   sudo git clone <repo url> /opt/abhidham
   sudo chown -R www-data:www-data /opt/abhidham && sudo chmod 750 /opt/abhidham
   ```
3. **Database**: import the schema, then create a dedicated MySQL user for the app instead of
   using root:
   ```
   sudo mysql < /opt/abhidham/schema.sql
   sudo mysql -e "CREATE USER 'abhidham'@'localhost' IDENTIFIED BY '<strong password>';
     GRANT SELECT, INSERT, UPDATE, DELETE ON abhidham_registration.* TO 'abhidham'@'localhost';"
   ```
   The backup only reads (`SHOW CREATE TABLE`, `SELECT`), so the app needs no DDL rights.
   Restoring a backup is done as root.
4. **Config**: copy `config.local.php.example` to `config.local.php`. Fill in the DB user from
   step 3 and the SMTP account, and set `backup.directory` (default `<app>/backups`). Make it
   readable only by `www-data`:
   ```
   sudo -u www-data cp /opt/abhidham/config.local.php.example /opt/abhidham/config.local.php
   sudo chmod 640 /opt/abhidham/config.local.php    # then edit it with sudoedit
   ```
5. **First admin**:
   `sudo -u www-data php /opt/abhidham/scripts/create_admin.php <username> <email> <password>`.
6. **nginx**: an allowlist. Only the public pages, admin pages and `assets/` are served, and
   everything else returns 404, so docs, `backups/` (full personal-data dumps), `logs/`, `.git` and
   config files are never downloadable. Site config (`/etc/nginx/sites-enabled/abhidham`):
   ```nginx
   server {
       server_name <your domain>;
       root /opt/abhidham;
       index index.php;
       server_tokens off;

       add_header X-Frame-Options "DENY" always;
       add_header X-Content-Type-Options "nosniff" always;
       add_header Referrer-Policy "same-origin" always;
       add_header Strict-Transport-Security "max-age=31536000" always;

       location = / { }
       location ^~ /assets/ { try_files $uri =404; }
       location ~ ^/(index|register|registration-form|checkin|lookup|books)\.php$ { include snippets/abhidham-php.conf; }
       location ~ ^/admin/[a-z_]+\.php$ { include snippets/abhidham-php.conf; }
       location / { return 404; }
   }
   ```
   and `/etc/nginx/snippets/abhidham-php.conf`:
   ```nginx
   fastcgi_pass unix:/run/php/php8.5-fpm.sock;   # match your PHP-FPM version
   fastcgi_index index.php;
   fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
   include fastcgi_params;
   ```
   Ubuntu's `nginx.conf` turns `gzip on` but compresses only HTML. To also compress the text assets
   (the registration form's postcode lookup `assets/data/thai_postcodes.json` is ~264 KB, ~52 KB
   gzipped), add `/etc/nginx/conf.d/gzip-assets.conf`:
   ```nginx
   gzip_types application/json text/css application/javascript text/javascript;
   gzip_vary on;
   gzip_comp_level 6;
   ```
   **A new top-level public `.php` page must be added to the regex**, or it will return 404.
   Run `sudo nginx -t && sudo systemctl reload nginx` after any change.
7. **HTTPS**: `sudo certbot --nginx -d <your domain>`. Certbot adds the `listen 443 ssl` and
   certificate lines plus the HTTP-to-HTTPS redirect. HTTPS is required: the session cookie is
   only marked `Secure` over HTTPS, and HSTS is sent.
8. **PHP settings**: `display_errors = Off`, `log_errors = On`, `expose_php = Off`, and
   `session.upload_progress.enabled = 0`. The app never uses upload progress, and turning it off
   closes the session path of CVE-2026-109619. The VM keeps these in
   `/etc/php/8.5/mods-available/abhidham-hardening.ini` (first line `; priority=99`), enabled with
   `sudo phpenmod -v 8.5 abhidham-hardening`. Then restart PHP-FPM. PHP-FPM workers have no
   error log by default, so `error_log()` output (e.g. a refused OTP email) is lost. Give the pool
   one in `/etc/php/8.5/fpm/pool.d/www.conf`: `php_admin_value[error_log] =
   /var/log/php8.5-fpm-app.log` (file owned by `www-data`, mode 640, plus a logrotate entry). Keep the PHP packages
   patched (`sudo apt-get update && sudo apt-get upgrade`, then restart PHP-FPM).
9. **Scheduled jobs** (`sudo crontab -u www-data -e`). Output goes to `logs/`, which nginx never
   serves:
   ```
   0 23 * * 6 /usr/bin/php /opt/abhidham/cron/backup.php >> /opt/abhidham/logs/backup.log 2>&1
   0 * * * * /usr/bin/php /opt/abhidham/cron/clear_expired_otp.php >> /opt/abhidham/logs/clear_expired_otp.log 2>&1
   ```
   Create `logs/` and `backups/` first, owned by `www-data`.
10. **Check from outside**: `curl -I https://<your domain>/checkin.php` should return 200 with the four
    security headers and a `Set-Cookie` showing `secure; HttpOnly; SameSite=Lax`. (`/` itself
    redirects to it with a 302 and no cookie while nothing is open.)
    `/README.md`, `/config.local.php`, `/backups/` and `/.git/config` should return 404. Then log in
    to `/admin/login.php` (the OTP email proves SMTP works) and run a manual backup from
    `/admin/backup.php`.
11. Open a batch's registration and create its class schedule (next section).

## Production installation (shared hosting, e.g. Hostinger hPanel)

This is how production runs. Shared hosting has no root, no nginx and no crontab command; the web
server is LiteSpeed/Apache.
The app needs no code changes, only:

1. **PHP**: select 8.5 in the panel, then check that both the web PHP and the SSH/cron CLI
   (`php -v`) report at least the version listed under Requirements. In the panel's PHP options: switch
   `expose_php` and `display_errors` off, `log_errors` on with `error_log` in a folder outside
   `public_html`, lower `upload_max_filesize`/`post_max_size` to a few MB (the CSV import is the
   only upload), and raise `session.gc_maxlifetime` to 3600 so admin sessions aren't purged before
   the app's 1-hour idle timeout. On Hostinger (CloudLinux PHP Selector) the same options can be set
   over SSH, for web and CLI alike: `selectorctl --version=8.5 --add-options=session.gc_maxlifetime:3600,expose_php:Off,log_errors:On,display_errors:Off,upload_max_filesize:1024M,post_max_size:1024M`.
   The selector may offer nothing below 1024M for uploads and no `error_log` setting; errors then
   go to `error_log` files next to the failing script, which the `.htaccess` allowlist never serves.
2. **Code**: `git clone` the repo (public, HTTPS) into the domain's `public_html`. The repo's
   `.htaccess` is the nginx allowlist for Apache/LiteSpeed: only the six public pages,
   `admin/*.php` and static files under `assets/` are served, everything else is 404, and HTTP
   redirects to HTTPS. It also sends the same four security headers as the nginx block and strips
   `X-Powered-By`.
3. **Database**: create the database and user in the panel (both get the account prefix, e.g.
   `u123_…`). `schema.sql` starts with `CREATE DATABASE`/`USE`, which a panel user can't run:
   import it with those lines removed (or via phpMyAdmin), or restore a `.sql.gz` backup, which
   recreates every table. `db_host` is `localhost`.
4. **`config.local.php`** (mode 600): use external SMTP (STARTTLS on 587; `encryption => 'ssl'` on
   465 if 587 is blocked) and set `backup.directory` to a folder **outside** `public_html`.
5. **Cron** (panel → Cron Jobs, "Custom" type; no crontab over SSH): `/usr/bin/php <app dir>/cron/clear_expired_otp.php`
   hourly and `/usr/bin/php <app dir>/cron/backup.php` weekly, each appending `>> <log dir>/<job>.log 2>&1`
   to a log folder outside `public_html` (mode 700). The panel schedules in **server time, which is
   often UTC** (`date` over SSH), not Bangkok time: Saturday 23:00 Bangkok is `0 16 * * 6` in UTC.
   Hostinger's cron creates the log file but its output may never reach it, so an empty log is
   not a failure. Each job's last output (e.g. a wrong path's `Could not open input file`) is in
   `~/.logs/cronjob_<id>`, overwritten on every run. Also check the effect: a `backup_runs` row
   with `triggered_by = scheduled` at the scheduled time (a manual `php cron/backup.php` logs
   `scheduled` too), or an expired `otp_codes` row gone after the next hour.
6. **SSL**: enable the panel's free certificate. If a CDN sits in front, confirm `REMOTE_ADDR` is
   still the visitor's IP (rate limiting keys on it), or turn the CDN off. Connecting a new domain
   to the site (or changing its domain) moves it to `domains/<new domain>/public_html`, resets
   `config.local.php` to 644 and leaves the cron jobs pointing at the old path (they then fail
   with `Could not open input file`). Afterwards: `chmod 600 config.local.php`, delete both cron
   jobs and add them again with the new path, and check the first hourly run's output. If the
   mail sender is on the old domain, change it too (step 7). The old address stops resolving
   unless you add a redirect for it in the panel. Nothing in the code names the domain, so no
   code change is needed.
7. **Email DNS** for the OTP/backup sender's domain: an SPF record including the SMTP provider and
   ending in `~all` (not `?all`), the provider's DKIM record, and a DMARC record
   (`_dmarc` TXT `v=DMARC1; p=none; rua=mailto:<you>`, tightened to `quarantine` once reports are
   clean). Without them OTP emails can land in spam and the domain can be spoofed. The sender is
   only `mail.from_email` in `config.local.php`. To change it, first validate the new address or
   its domain with the SMTP provider (e.g. Mailjet's Senders & Domains), then copy
   `config.local.php` (mode 600, outside `public_html`), edit that one line (the SMTP login stays
   the same) and log in to the admin pages to test: an unvalidated sender makes every OTP email
   fail, so admins can't log in until it's fixed or the old value is restored.
8. **Check from outside** as in step 10 above.

Deploying there is `git pull --ff-only` in the app directory as the account user (no
`sudo -u www-data`), then `chmod 600 config.local.php` and `php -l` on the changed files;
migrations run with the panel's database user. If the panel's Git
auto-deploy is enabled instead, every push to `master` goes live within seconds, so protect the
GitHub account (2FA) and the `master` branch. Hostinger's publish step resets `config.local.php`
to 644, so run `chmod 600 config.local.php` after every deploy.

## Before students can register or check in

An admin with feature 1 needs to, starting from `/admin/batches.php` (dashboard link 1):
1. Create a batch (รุ่น) and open its registration. Only the latest batch (highest number) can
   have its registration opened or closed.
2. Click the batch's จัดการห้องเรียน link (`/admin/classes.php?batch_id=`) and create a class
   instance (batch + level). There's no start date to enter here.
3. Click its จัดการตารางเรียน link, which opens `/admin/schedule.php` and is shown only for each
   batch's highest class level. Enter the start date, number of sessions and weekdays to generate
   the recurring session schedule; individual sessions can be cancelled there. The class's start date
   shown on both pages is its first non-cancelled session.

When a batch finishes a level, close that class on `/admin/classes.php` (ปิดห้องเรียน): students can
no longer check in to it (they can still view their progress) and its schedule becomes read-only.
It can be reopened from the same page.

### Book shipping confirmation (ยืนยันการรับหนังสือ)

The textbooks are free; students only confirm the address to ship them to.
1. **Open it:** on `/admin/classes.php`, click เปิดยืนยันการรับหนังสือ on the class whose books are
   going out. While any class is open, every public page shows the ยืนยันการรับหนังสือ menu link
   and `/` shows a card listing the open classes. Students of that class (their current ห้องเรียน) confirm on `/books.php`, once each per round (รอบ).
2. **Follow progress:** `/admin/reports.php` → ยืนยันการรับหนังสือ tab shows the confirmed and
   not-yet-confirmed counts per class and round. Click a class (or one of its rounds) for its
   shipping list. The CSV export is the list for the shipping staff.
3. **Close it:** click ปิดยืนยันการรับหนังสือ on the same page. The class leaves the card, and the
   menu link disappears once no class is open; the report and CSV stay available.
4. **Ship again to the same class (round 2, 3, ...):** with the round closed, click
   เปิดรอบใหม่ (รอบที่ N) on `/admin/classes.php` (shown once the current round has at least one
   confirmation). Every student of the class can confirm again; the form starts from their previous
   round. เปิดรอบที่ N อีกครั้ง reopens the same round instead (for students who missed it).

On a database that predates rounds, apply `migrations/2026-11-book-rounds.sql` (existing
confirmations become round 1).

On a database that predates this feature, apply `migrations/2026-11-book-confirmations.sql` and add
`'book_confirm'` to `config.local.php['rate_limit']` (see `config.local.php.example`). Before opening
it for imported students, run `php scripts/normalize_addresses.php` (then `--apply`). Otherwise a
registration address whose จังหวัด/อำเภอ/ตำบล doesn't fit its postcode (e.g. กรุงเทพฯ) is refused
when the student copies it.

### CSV import

CSV-imported students also need their batch to exist first; the import refuses a file that
references a batch that hasn't been created.

After an import, the next generated student ID follows the **highest** imported ID of its prefix group;
gaps aren't filled. Importing a high test ID therefore moves the numbering: with 7903 in the file, the
next นาย/นาง/นางสาว/อื่นๆ student of รุ่น 7 gets 7904. The counters are in `student_id_sequences`.

## Scheduled jobs

- `cron/backup.php` — CLI script (`php cron/backup.php`) that dumps the database
  to a timestamped, gzip-compressed `.sql.gz` file under the configured `backup.directory`
  and emails it as an attachment to the recipients set on the backup page. Run it weekly
  (e.g. Saturday night).
- `cron/clear_expired_otp.php` — CLI script that deletes expired rows from
  `otp_codes`. Run it frequently (e.g. hourly), since OTP codes are short-lived.

Point Windows Task Scheduler (or cron on Linux) at both on whatever interval you need.

## Maintenance scripts

- `scripts/create_admin.php` — create an admin user (see Local setup step 3 / Production installation step 5).
- Features 0, 6 and 7 (manage admins, CSV import, edit student) were added later. To grant them to every
  existing admin on a database set up before them, run once:
  ```sql
  INSERT IGNORE INTO admin_permissions (admin_user_id, feature)
  SELECT u.id, f.n FROM admin_users u CROSS JOIN (SELECT 0 n UNION SELECT 6 UNION SELECT 7) f;
  ```
- Backup was renumbered from feature 5 to feature 9. On a database set up before that, run once:
  ```sql
  UPDATE admin_permissions SET feature = 9 WHERE feature = 5;
  ```
- The `app_settings` table (backup email recipients) was added later. On a database set up before
  it, run once:
  ```sql
  CREATE TABLE IF NOT EXISTS app_settings (
      setting_key VARCHAR(100) PRIMARY KEY,
      setting_value TEXT NOT NULL
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
  ```
- Resetting test data (e.g. before a new round of testing): back up first, then delete, in this
  FK-safe order, `checkins`, `book_confirmations`, `promotions`, `students`, `student_id_sequences`, `sessions`,
  `class_instances`, `batches` (and optionally `rate_limit_hits`, `backup_runs`). Use `DELETE`
  inside a transaction rather than `TRUNCATE` (which fails on FK-referenced tables), then reset
  `AUTO_INCREMENT = 1`. Admin accounts, permissions, `class_levels` and `app_settings` are kept.
- Clearing only some students (e.g. to re-import them): back up first, then in one transaction delete
  their `checkins`, `book_confirmations` and `promotions`, then the `students` rows, then fix
  `student_id_sequences`, or new IDs continue from the deleted ones. Set `last_seq` to the count of the
  highest ID left in the group, ignoring test IDs: its last 2 digits for พระ and the สิกขมานา/สามเณร/สามเณรี/แม่ชี
  group (7104 → 4), its last 3 digits minus 200 for นาย/นาง/นางสาว/อื่นๆ (7299 → 99). Delete the row if
  nobody is left. Skip `AUTO_INCREMENT`.
- `scripts/normalize_whitespace.php` — one-off cleanup that applies the input whitespace rules
  (`includes/input.php`) to rows stored before those rules existed. Idempotent; back up first.
- `scripts/normalize_addresses.php` — one-off cleanup that rewrites students' จังหวัด/อำเภอ/ตำบล to
  the postcode data's spelling (e.g. กรุงเทพฯ → กรุงเทพมหานคร), the same check the CSV import
  applies, and lists the addresses that don't fit their postcode. Dry run by default; `--apply`
  writes. Idempotent; back up first.
- `scripts/add_local_postcodes.php` — adds our local postcode additions to
  `assets/data/thai_postcodes.json`. Run it after regenerating that file, or after adding a line to its
  list. Only adds, idempotent, doesn't touch the database.

## Deploying

Both servers run the app as a git checkout of this repo, with `config.local.php`, backups and logs
living only on the server:
- **Staging**, the Linux VM: the checkout is owned by the web server user (`www-data`).
- **Production**, the shared hosting: the checkout is owned by the account user, so run the commands
  below without `sudo -u www-data`, and run `chmod 600 config.local.php` after the pull. Auto-deploy is
  off, so a push alone publishes nothing.

To deploy, do steps 2-5 on staging first, check the result, then repeat them on production:

1. Commit and push to `master`.
2. On the server, back up first if the change touches data:
   `sudo -u www-data php cron/backup.php`
3. Apply any new file in `migrations/` (after the backup), once, in name order:
   `mysql <db name> < migrations/<file>.sql`. `schema.sql` already includes them for fresh installs.
   Migrations are written so the code already running keeps working, so apply them **before** the
   pull: new code may depend on them (e.g. `2026-11-class-start-date-optional.sql` must run before
   the code that stops writing `class_instances.start_date`, `2026-11-class-closed.sql` before
   the code that reads `class_instances.is_closed`, `2026-11-book-confirmations.sql` before the
   code that reads `class_instances.book_confirmation_open`, which every public page queries for its menu,
   and `2026-11-book-rounds.sql` before the code that reads `book_round` / `round_no`).
   A deploy that adds a `config.local.php` key (e.g. `rate_limit.book_confirm`, `rate_limit.otp_resend`) also needs it added
   to the server's copy. A missing rate-limit key silently means no limit. On a host with Git auto-deploy, which
   publishes on every push, apply them before pushing.
4. Pull as the web server user so file ownership stays consistent with the cron jobs:
   `sudo -u www-data git -C <app dir> pull --ff-only`
5. Lint: `php -l` on the changed files, then smoke-test the affected pages.

Pages link the stylesheet as `assets/style.css?v=<file mtime>` (`styleSheetHref()`), so a pull that
changes `style.css` reaches every browser at once (iOS Safari included); nobody needs to clear a
cache. A new page must link it the same way.

Migrations change the schema, so apply them as MySQL root, not the app's restricted user (on shared
hosting, the panel's database user can run them). nginx is
an allowlist (see Production installation step 6): a deploy that adds a new top-level public `.php`
page must also add it to the nginx regex and to `.htaccess` (shared hosting), or it will return 404. Check from outside with
`curl -I https://<site>/<path>`; anything not on the allowlist should return 404.

To roll back, `git reset --hard <previous commit>` in the app directory (and restore the backup
with `gunzip -c backups/<file>.sql.gz | mysql <db name>` if data was changed; older backups are
plain `.sql`: `mysql <db name> < backups/<file>.sql`).

**Backups taken before 23 December 2026, 00:15 (Bangkok time)** count student IDs the old way, which
skipped 7300, 7400, ... With the current code, a restored นาย/นาง/นางสาว/อื่นๆ counter above 99 would
generate an ID that already exists (รุ่น 7: 232 stood for 7434, but now gives 7433 next). After
restoring such a backup, convert the counters **once** (232 becomes 234, so the next ID is 7435):

```sql
UPDATE student_id_sequences SET last_seq = last_seq + FLOOR((last_seq - 1) / 99)
WHERE prefix_group = 2 AND last_seq > 99;
```

## Rate limiting

`includes/rate_limit.php` throttles every public form (register, check-in, lookup, books: `book_confirm`) by client IP,
using the thresholds in `config.local.php['rate_limit']`. Admin login and OTP verification are
throttled more defensively, on independent buckets so neither a single source nor a distributed
one can brute-force an account:

- `admin_login` — by IP, catches one source spraying many accounts.
- `admin_login_account` — by username, catches one account attacked from many IPs.
- `otp_verify` — by the pending admin ID, caps guesses against a valid login's OTP code.
- `otp_resend` — by the pending admin ID, caps the OTP page's resend button (on top of its fixed
  120-second wait between emails).

## Security notes

- SQL: prepared statements with `bind_param` throughout. The only concatenated SQL is `(int)` casts,
  whitelisted sort columns/directions, or constant table names.
- XSS: every user-supplied value is printed with `htmlspecialchars()`.
- CSRF: every POST handler calls `verifyCsrf()`, including logout, which is a POST button
  (a GET to `admin/logout.php` just redirects).
- Session cookie: `HttpOnly`, `SameSite=Lax`, `Secure` over HTTPS, strict mode
  (`ensureSessionStarted()` in `includes/csrf.php`). Admin sessions expire after 1 hour idle
  (`ADMIN_IDLE_TIMEOUT_SECONDS` in `includes/auth.php`).
- OTP: only the newest code is valid; a new login retires earlier unused codes.
- CSV exports pass data rows through `csvSafe()` (`includes/input.php`), so applicant text starting
  with `= + - @` can't run as an Excel formula.
- Registration errors are passed back in the session, never in the URL, so nobody can craft a
  link that shows their own message on the site.
- The mailer aborts if STARTTLS fails rather than sending SMTP credentials unencrypted.
- Backups (emailed as attachments) contain all personal data and admin password hashes. Keep the
  recipient list to trusted addresses.
- By design, students identify themselves by student ID + exact name only (no password). Lookup
  returns a student ID for an exact name, and rate limiting is the main protection.
- Server packages: keep PHP and nginx patched (`unattended-upgrades` installs Ubuntu security
  updates). Ubuntu's nginx (1.24.0 on 24.04) gets security fixes backported without changing its
  version number. To check an [nginx.org advisory](https://nginx.org/en/security_advisories.html),
  search the changelog for the CVE instead of comparing versions:
  `zcat /usr/share/doc/nginx/changelog.Debian.gz | grep CVE-YYYY-NNNNN`. PHP from the ondrej/php
  PPA follows upstream versions, so for PHP, compare `php-fpm8.5 -v` against the fixed version in
  the advisory.

## Known simplifications

- The SMTP mailer (`includes/mailer.php`) is a minimal hand-rolled client (OTP and
  backup emails only, plain-text body with optional attachments; refuses to authenticate if
  STARTTLS fails). Swap in PHPMailer if you need HTML email.
- Resetting an admin's password doesn't end that admin's sessions that are already logged in; they
  expire after the 1-hour idle timeout. Disable the account to cut access immediately.
- Only the นาย/นาง/นางสาว/อื่นๆ student-ID group continues past 99 students in a batch, counting
  straight on (รุ่น 7: 7201-7299, 7300-7399, 7400...; 7200 is never used). พระ (7001-7099) and the
  สิกขมานา/สามเณร/สามเณรี/แม่ชี group (7101-7199) stop at 99 and fall back to manual ID entry in
  that (unlikely) case — see `DESIGN.md` section 5.
- An admin's feature permissions are set when the account is created and can't be changed from
  the UI afterwards (only password, enabled state, or deletion). Adjust `admin_permissions` in SQL
  if needed.
- An admin who has promoted students can't be deleted (`promotions.promoted_by` keeps that
  history); disable the account instead.
- The CSV import reads columns by position, not by header name, and always skips the first row,
  so keep the template's column order. Columns from "จังหวัด" onward are optional and new ones are
  only ever appended, so files made from an older, shorter template still import. "ทราบข่าวจากช่องทางใด"
  may list several options separated by commas; "รหัสนักศึกษาเดิม" is kept only when
  "นักศึกษาเก่าหรือใหม่" is the เก่า option. A blank "ประเทศ" (the last columns are ประเทศ,
  อำเภอ/เขต, ตำบล/แขวง) means Thailand.
  - **Thai addresses with a postcode** are matched against the postcode list. Each filled
    จังหวัด/อำเภอ/ตำบล must belong to the postcode, or the row is skipped.
  - **Variant spellings** (กรุงเทพฯ, กทม., the จ./อ./ต./เขต/แขวง prefixes) are stored with the
    list's spelling, and the page lists every correction.
  - **Blank parts** are allowed.
  - **Students imported before this check:** run `scripts/normalize_addresses.php`.
- The registration form's Thai address lookup (`assets/data/thai_postcodes.json`, postcode →
  จังหวัด → อำเภอ → ตำบล) is a static snapshot generated from `geography.json` of
  [thailand-geography-json](https://github.com/thailand-geography-data/thailand-geography-json)
  (Thai postcodes, provinces, districts and sub-districts). To update it, download a newer
  `geography.json` from there, regenerate the file in the same nested shape, run
  `php scripts/add_local_postcodes.php` and redeploy. Public registration rejects any combination
  that isn't in the file.
  - **Local additions** (not in `geography.json`) are listed in `scripts/add_local_postcodes.php`: a few
    added on request, plus the postcodes for 143 ตำบล from Thailand Post's list (PDF, May 2561). They
    are added next to the existing postcodes, so both are accepted.
  - **Split ตำบล:** Thailand Post gives some หมู่ a different postcode. The form doesn't check หมู่, so it
    accepts either postcode for the whole ตำบล.
  - **Left out on purpose:** 9 ตำบล where that list looks older than our data: บางเกลือ, บางวัว, บางสมัคร and
    หอมศีล in บางปะกง (24180 here, 24130 there), and โคกสูง, จอหอ, ตลาด, บ้านโพธิ์ and หนองไข่น้ำ in
    เมืองนครราชสีมา (30310 here, 30000 there). Postcodes for a single building or site are left out too.
- Sorting Thai names/prefixes in the admin report uses MySQL's collation, which doesn't apply Thai
  leading-vowel ordering (e.g. แม่ชี sorts after สามเณร). Proper Thai sorting would need PHP's
  `intl` extension.
