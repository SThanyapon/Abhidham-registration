CREATE DATABASE IF NOT EXISTS abhidham_registration
    CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;

USE abhidham_registration;

CREATE TABLE batches (
    id INT AUTO_INCREMENT PRIMARY KEY,
    batch_no INT NOT NULL UNIQUE,
    name VARCHAR(255),
    registration_open BOOLEAN NOT NULL DEFAULT FALSE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE class_levels (
    id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(100) NOT NULL UNIQUE,
    sort_order INT NOT NULL UNIQUE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE class_instances (
    id INT AUTO_INCREMENT PRIMARY KEY,
    batch_id INT NOT NULL,
    class_level_id INT NOT NULL,
    start_date DATE NULL, -- legacy, no longer written: the start date is the first non-cancelled session
    is_closed BOOLEAN NOT NULL DEFAULT FALSE, -- closed ห้องเรียน: no check-ins, schedule read-only
    book_confirmation_open BOOLEAN NOT NULL DEFAULT FALSE, -- the current round of book-shipping confirmation is open (books.php)
    book_round TINYINT UNSIGNED NOT NULL DEFAULT 1, -- current ยืนยันการรับหนังสือ round (admin/classes.php opens the next)
    UNIQUE (batch_id, class_level_id),
    FOREIGN KEY (batch_id) REFERENCES batches(id),
    FOREIGN KEY (class_level_id) REFERENCES class_levels(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE sessions (
    id INT AUTO_INCREMENT PRIMARY KEY,
    class_instance_id INT NOT NULL,
    session_number INT NOT NULL,
    session_date DATE NOT NULL,
    is_cancelled BOOLEAN NOT NULL DEFAULT FALSE,
    UNIQUE (class_instance_id, session_number),
    FOREIGN KEY (class_instance_id) REFERENCES class_instances(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE students (
    id INT AUTO_INCREMENT PRIMARY KEY,
    student_no VARCHAR(10) UNIQUE,
    prefix VARCHAR(50) NOT NULL,
    prefix_other VARCHAR(100),
    full_name VARCHAR(255) NOT NULL,
    age INT,
    address TEXT,
    country VARCHAR(100),
    province VARCHAR(100),
    district VARCHAR(100),
    sub_district VARCHAR(100),
    postal_code VARCHAR(20),
    phone VARCHAR(50) NOT NULL,
    line_name VARCHAR(255),
    line_id VARCHAR(100),
    heard_from VARCHAR(255),
    heard_from_other VARCHAR(255),
    student_type VARCHAR(100),
    student_type_other VARCHAR(255),
    previous_student_no VARCHAR(20),
    reference_person VARCHAR(255),
    study_reason TEXT,
    zoom_skill VARCHAR(50),
    zoom_skill_other VARCHAR(255),
    joined_classroom VARCHAR(50),
    joined_classroom_other VARCHAR(255),
    batch_id INT NOT NULL,
    current_class_level_id INT,
    status ENUM('pending', 'approved', 'rejected') NOT NULL DEFAULT 'pending',
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (batch_id) REFERENCES batches(id),
    FOREIGN KEY (current_class_level_id) REFERENCES class_levels(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE checkins (
    id INT AUTO_INCREMENT PRIMARY KEY,
    student_id INT NOT NULL,
    session_id INT NOT NULL,
    checked_in_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (student_id, session_id),
    FOREIGN KEY (student_id) REFERENCES students(id),
    FOREIGN KEY (session_id) REFERENCES sessions(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- ยืนยันการรับหนังสือ: one shipping address per student, ห้องเรียน and round (books.php)
CREATE TABLE book_confirmations (
    id INT AUTO_INCREMENT PRIMARY KEY,
    student_id INT NOT NULL,
    class_instance_id INT NOT NULL,
    round_no TINYINT UNSIGNED NOT NULL DEFAULT 1, -- class_instances.book_round when confirmed
    recipient_name VARCHAR(255) NOT NULL,
    phone VARCHAR(50) NOT NULL,
    address TEXT NOT NULL,
    country VARCHAR(100),
    province VARCHAR(100),
    district VARCHAR(100),
    sub_district VARCHAR(100),
    postal_code VARCHAR(20),
    same_as_registration BOOLEAN NOT NULL DEFAULT FALSE,
    confirmed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_book_round (student_id, class_instance_id, round_no),
    FOREIGN KEY (student_id) REFERENCES students(id),
    FOREIGN KEY (class_instance_id) REFERENCES class_instances(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE admin_users (
    id INT AUTO_INCREMENT PRIMARY KEY,
    username VARCHAR(100) NOT NULL UNIQUE,
    email VARCHAR(255) NOT NULL UNIQUE,
    password_hash VARCHAR(255) NOT NULL,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE promotions (
    id INT AUTO_INCREMENT PRIMARY KEY,
    student_id INT NOT NULL,
    from_class_level_id INT,
    to_class_level_id INT NOT NULL,
    promoted_by INT NOT NULL,
    promoted_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (student_id) REFERENCES students(id),
    FOREIGN KEY (from_class_level_id) REFERENCES class_levels(id),
    FOREIGN KEY (to_class_level_id) REFERENCES class_levels(id),
    FOREIGN KEY (promoted_by) REFERENCES admin_users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE student_id_sequences (
    batch_id INT NOT NULL,
    prefix_group TINYINT NOT NULL,
    last_seq INT NOT NULL DEFAULT 0,
    PRIMARY KEY (batch_id, prefix_group),
    FOREIGN KEY (batch_id) REFERENCES batches(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE admin_permissions (
    admin_user_id INT NOT NULL,
    feature TINYINT NOT NULL, -- 0=admins, 1=classes, 2=approvals, 3=reports, 4=promotions, 6=import, 7=edit students, 9=backup (5 unused)
    PRIMARY KEY (admin_user_id, feature),
    FOREIGN KEY (admin_user_id) REFERENCES admin_users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE otp_codes (
    id INT AUTO_INCREMENT PRIMARY KEY,
    admin_user_id INT NOT NULL,
    code_hash VARCHAR(255) NOT NULL,
    expires_at TIMESTAMP NOT NULL,
    consumed BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (admin_user_id) REFERENCES admin_users(id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE rate_limit_hits (
    id INT AUTO_INCREMENT PRIMARY KEY,
    form_key VARCHAR(50) NOT NULL,
    identifier VARCHAR(100) NOT NULL,
    hit_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    INDEX (form_key, identifier, hit_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

CREATE TABLE backup_runs (
    id INT AUTO_INCREMENT PRIMARY KEY,
    file_path VARCHAR(500) NOT NULL,
    triggered_by ENUM('manual', 'scheduled') NOT NULL,
    emailed_to VARCHAR(255),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Admin-editable settings (key/value), e.g. backup_recipient_email (comma-separated)
CREATE TABLE app_settings (
    setting_key VARCHAR(100) PRIMARY KEY,
    setting_value TEXT NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

-- Seed the fixed class level progression path
INSERT INTO class_levels (name, sort_order) VALUES
    ('จูฬอาภิธรรมิกะตรี (จูฬตรี)', 1),
    ('จูฬอาภิธรรมิกะโท (จูฬโท)', 2),
    ('จูฬอาภิธรรมิกะเอก (จูฬเอก)', 3),
    ('มัชฌิมอาภิธรรมิกะตรี (มัชฌิมตรี)', 4),
    ('มัชฌิมอาภิธรรมิกะโท (มัชฌิมโท)', 5),
    ('มัชฌิมอาภิธรรมิกะเอก (มัชฌิมเอก)', 6),
    ('มหาอาภิธรรมิกะตรี (มหาตรี)', 7),
    ('มหาอาภิธรรมิกะโท (มหาโท)', 8),
    ('มหาอาภิธรรมิกะเอก (มหาเอก)', 9);
