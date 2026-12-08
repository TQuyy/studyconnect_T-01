-- ============================================================================
-- DATABASE SCHEMA: UNIVERSITY LEARNING COMMUNITY (MVP - SRS v0.3)
-- Dialect: PostgreSQL 15+
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- ============================================================================
-- 1. ENUM TYPES (CHUẨN HÓA TRẠNG THÁI & VAI TRÒ)
-- ============================================================================

CREATE TYPE account_status AS ENUM (
    'Pending Verification',
    'Active',
    'Temporarily Suspended',
    'Disabled'
);

CREATE TYPE system_role_type AS ENUM (
    'Student',
    'Moderator',
    'DepartmentAdmin',
    'SchoolAdmin'
);

CREATE TYPE group_privacy_type AS ENUM (
    'Public',
    'Private'
);

CREATE TYPE group_status AS ENUM (
    'Pending Approval',
    'Active',
    'Full',
    'Locked',
    'Archived',
    'Rejected'
);

CREATE TYPE member_group_role AS ENUM (
    'Member',
    'ViceLeader',
    'Leader'
);

CREATE TYPE join_request_status AS ENUM (
    'Pending',
    'Approved',
    'Rejected',
    'Cancelled',
    'Waitlisted',
    'Expired'
);

CREATE TYPE download_request_status AS ENUM (
    'Pending',
    'Approved',
    'Rejected',
    'Revoked',
    'Expired'
);

CREATE TYPE report_target_type AS ENUM (
    'User',
    'Message',
    'File',
    'Group',
    'Review'
);

CREATE TYPE report_status AS ENUM (
    'New',
    'In Review',
    'Escalated',
    'Resolved',
    'Rejected'
);

CREATE TYPE meeting_status AS ENUM (
    'Scheduled',
    'In Progress',
    'Ended'
);

-- ============================================================================
-- 2. NHÓM BẢNG TỔ CHỨC, NGƯỜI DÙNG & PHÂN QUYỀN
-- ============================================================================

-- Cấu hình hệ thống (domain email trường, thời hạn xóa, sĩ số waitlist...)
CREATE TABLE system_configs (
    config_key      VARCHAR(100) PRIMARY KEY,
    config_value    TEXT NOT NULL,
    description     TEXT,
    updated_by      UUID,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Khoa / Bộ môn
CREATE TABLE departments (
    department_id   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    code            VARCHAR(30) UNIQUE NOT NULL,
    name            VARCHAR(150) NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Tài khoản người dùng
CREATE TABLE users (
    user_id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    email           VARCHAR(255) UNIQUE NOT NULL,
    password_hash   TEXT NOT NULL,
    full_name       VARCHAR(150) NOT NULL,
    avatar_url      TEXT,
    status          account_status NOT NULL DEFAULT 'Pending Verification',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Mã OTP xác thực email trường (BR-02, FR-AUTH-03)
CREATE TABLE email_otps (
    otp_id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    otp_code_hash   TEXT NOT NULL,
    expires_at      TIMESTAMPTZ NOT NULL,
    attempt_count   INT NOT NULL DEFAULT 0,
    resend_count    INT NOT NULL DEFAULT 0,
    is_used         BOOLEAN NOT NULL DEFAULT FALSE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Hồ sơ sinh viên & cài đặt quyền riêng tư (FR-PROFILE-01..04)
CREATE TABLE student_profiles (
    user_id             UUID PRIMARY KEY REFERENCES users(user_id) ON DELETE CASCADE,
    student_code        VARCHAR(30) UNIQUE,
    department_id       UUID REFERENCES departments(department_id) ON DELETE SET NULL,
    major               VARCHAR(150),
    cohort_year         INT,
    bio                 TEXT,
    privacy_settings    JSONB NOT NULL DEFAULT '{"show_student_code": false, "show_bio": true}'::jsonb,
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Phân vai trò & phạm vi quản trị (Admin trường, Admin khoa, Moderator, Sinh viên)
CREATE TABLE user_role_assignments (
    assignment_id       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id             UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    role                system_role_type NOT NULL,
    department_id       UUID REFERENCES departments(department_id) ON DELETE CASCADE,
    assigned_category   VARCHAR(100), -- Tag phân công cho Moderator nếu có
    assigned_by         UUID REFERENCES users(user_id) ON DELETE SET NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_user_role_dept UNIQUE (user_id, role, department_id)
);

-- ============================================================================
-- 3. NHÓM BẢNG PHÒNG HỌC TẬP, THÀNH VIÊN & DANH SÁCH CHỜ
-- ============================================================================

-- Phòng học tập (FR-GROUP-01..12, BR-04..13)
CREATE TABLE study_groups (
    group_id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name                VARCHAR(200) NOT NULL,
    description         TEXT,
    subject_name        VARCHAR(150) NOT NULL,
    group_type          VARCHAR(50) NOT NULL, -- VD: Ôn thi, Đồ án, Nghiên cứu, Ngoại ngữ
    department_id       UUID REFERENCES departments(department_id) ON DELETE SET NULL,
    major               VARCHAR(150),
    purpose             TEXT NOT NULL,
    purpose_committed   BOOLEAN NOT NULL DEFAULT FALSE,
    privacy             group_privacy_type NOT NULL DEFAULT 'Public',
    invite_code_hash    TEXT, -- Dùng cho phòng Private (FR-GROUP-08)
    max_members         INT NOT NULL CHECK (max_members BETWEEN 5 AND 30),
    waitlist_limit      INT NOT NULL DEFAULT 5 CHECK (waitlist_limit BETWEEN 2 AND 5),
    require_approval    BOOLEAN NOT NULL DEFAULT TRUE, -- BR-09
    status              group_status NOT NULL DEFAULT 'Pending Approval',
    rejection_reason    TEXT,
    expires_at          TIMESTAMPTZ, -- NULL nếu không thời hạn (FR-GROUP-11)
    created_by          UUID NOT NULL REFERENCES users(user_id),
    approved_by         UUID REFERENCES users(user_id),
    last_activity_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(), -- Mốc tính 14 + 7 ngày (BR-12)
    inactivity_warned_at TIMESTAMPTZ,
    archived_at         TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Thành viên & chức vụ nội bộ trong phòng (Leader, ViceLeader, Member)
CREATE TABLE group_memberships (
    membership_id   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id        UUID NOT NULL REFERENCES study_groups(group_id) ON DELETE CASCADE,
    user_id         UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    group_role      member_group_role NOT NULL DEFAULT 'Member',
    is_active       BOOLEAN NOT NULL DEFAULT TRUE,
    joined_at       TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    left_at         TIMESTAMPTZ,
    CONSTRAINT uq_active_group_member UNIQUE (group_id, user_id)
);

-- Yêu cầu tham gia & Hàng đợi Waitlist (OPEN-02, FR-JOIN-01..09)
CREATE TABLE join_requests (
    request_id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id            UUID NOT NULL REFERENCES study_groups(group_id) ON DELETE CASCADE,
    user_id             UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    status              join_request_status NOT NULL DEFAULT 'Pending',
    waitlist_position   INT,
    slot_offered_at     TIMESTAMPTZ,
    offer_expires_at    TIMESTAMPTZ, -- Hạn giữ chỗ 24h (OPEN-02)
    reviewed_by         UUID REFERENCES users(user_id) ON DELETE SET NULL,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 4. NHÓM BẢNG TƯƠNG TÁC: CHAT, TÀI LIỆU, LỊCH RẢNH & VIDEO CALL DEMO
-- ============================================================================

-- Tin nhắn nhóm (FR-CHAT-01..05, OPEN-01: xóa trong 15 phút)
CREATE TABLE group_messages (
    message_id      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id        UUID NOT NULL REFERENCES study_groups(group_id) ON DELETE CASCADE,
    sender_id       UUID NOT NULL REFERENCES users(user_id),
    content         TEXT NOT NULL,
    is_deleted      BOOLEAN NOT NULL DEFAULT FALSE, -- Soft delete trên UI
    deleted_at      TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Tài liệu trong phòng (FR-FILE-01..07, BR-14, OPEN-01: xóa trong 24h)
CREATE TABLE group_files (
    file_id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id        UUID NOT NULL REFERENCES study_groups(group_id) ON DELETE CASCADE,
    owner_id        UUID NOT NULL REFERENCES users(user_id),
    file_name       VARCHAR(255) NOT NULL,
    mime_type       VARCHAR(100) NOT NULL,
    file_size_bytes BIGINT NOT NULL,
    storage_key     TEXT NOT NULL, -- Key lưu trên S3/Supabase Storage (không dùng public URL)
    is_deleted      BOOLEAN NOT NULL DEFAULT FALSE,
    deleted_at      TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Yêu cầu tải tài liệu (FR-FILE-04..06, BR-14)
CREATE TABLE file_download_requests (
    download_req_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    file_id         UUID NOT NULL REFERENCES group_files(file_id) ON DELETE CASCADE,
    requester_id    UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    status          download_request_status NOT NULL DEFAULT 'Pending',
    decided_by      UUID REFERENCES users(user_id) ON DELETE SET NULL,
    expires_at      TIMESTAMPTZ,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Khung giờ rảnh của thành viên (FR-TIME-01..04)
CREATE TABLE availability_slots (
    slot_id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id        UUID NOT NULL REFERENCES study_groups(group_id) ON DELETE CASCADE,
    user_id         UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    day_of_week     SMALLINT NOT NULL CHECK (day_of_week BETWEEN 0 AND 6), -- 0: CN, 1..6: T2..T7
    start_time      TIME NOT NULL,
    end_time        TIME NOT NULL,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_valid_time_range CHECK (end_time > start_time)
);

-- Phiên Video Call mô phỏng (FR-CALL-01..04)
CREATE TABLE simulated_meetings (
    meeting_id      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id        UUID NOT NULL REFERENCES study_groups(group_id) ON DELETE CASCADE,
    title           VARCHAR(200) NOT NULL,
    created_by      UUID NOT NULL REFERENCES users(user_id),
    status          meeting_status NOT NULL DEFAULT 'In Progress',
    started_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ended_at        TIMESTAMPTZ
);

-- ============================================================================
-- 5. NHÓM BẢNG ĐÁNH GIÁ ĐÓNG GÓP, BÁO CÁO, THÔNG BÁO & NHẬT KÝ HỆ THỐNG
-- ============================================================================

-- Chỉ số đóng góp hệ thống tự ghi nhận (OPEN-06)
CREATE TABLE contribution_metrics (
    metric_id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id            UUID NOT NULL REFERENCES study_groups(group_id) ON DELETE CASCADE,
    user_id             UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    valid_messages_cnt  INT NOT NULL DEFAULT 0,
    files_uploaded_cnt  INT NOT NULL DEFAULT 0,
    schedule_updates_cnt INT NOT NULL DEFAULT 0,
    system_score        NUMERIC(5,2) NOT NULL DEFAULT 0.00,
    peer_score          NUMERIC(5,2) NOT NULL DEFAULT 0.00,
    final_score         NUMERIC(5,2) NOT NULL DEFAULT 0.00, -- 50% system + 50% peer
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_metric_group_user UNIQUE (group_id, user_id)
);

-- Đánh giá đóng góp giữa các thành viên (FR-RATE-02..06, OPEN-07)
CREATE TABLE member_reviews (
    review_id       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    group_id        UUID NOT NULL REFERENCES study_groups(group_id) ON DELETE CASCADE,
    reviewer_id     UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    reviewee_id     UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    score           SMALLINT NOT NULL CHECK (score BETWEEN 1 AND 5),
    criteria_detail JSONB, -- Chi tiết tiêu chí: tích cực, chia sẻ tài liệu, đúng giờ...
    comment         TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_no_self_review CHECK (reviewer_id <> reviewee_id),
    CONSTRAINT uq_one_review_per_pair UNIQUE (group_id, reviewer_id, reviewee_id)
);

-- Báo cáo vi phạm & khiếu nại (FR-REPORT-01..06)
CREATE TABLE reports (
    report_id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    reporter_id         UUID NOT NULL REFERENCES users(user_id),
    target_type         report_target_type NOT NULL,
    target_id           UUID NOT NULL,
    department_id       UUID REFERENCES departments(department_id) ON DELETE SET NULL,
    reason              VARCHAR(150) NOT NULL,
    description         TEXT,
    status              report_status NOT NULL DEFAULT 'New',
    assigned_to         UUID REFERENCES users(user_id) ON DELETE SET NULL,
    resolution_note     TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Lịch sử xử lý kiểm duyệt & chuyển cấp (FR-REPORT-05..06)
CREATE TABLE moderation_actions (
    action_id       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    report_id       UUID NOT NULL REFERENCES reports(report_id) ON DELETE CASCADE,
    actor_id        UUID NOT NULL REFERENCES users(user_id),
    action_type     VARCHAR(50) NOT NULL, -- VD: ASSIGN, ESCALATE, RESOLVE, REJECT, LOCK_GROUP
    note            TEXT,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Thông báo người dùng
CREATE TABLE notifications (
    notification_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES users(user_id) ON DELETE CASCADE,
    title           VARCHAR(200) NOT NULL,
    body            TEXT NOT NULL,
    link_url        TEXT,
    is_read         BOOLEAN NOT NULL DEFAULT FALSE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Nhật ký thao tác quản trị (NFR-AUD-01, FR-ADMIN-09)
CREATE TABLE audit_logs (
    log_id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_id        UUID REFERENCES users(user_id) ON DELETE SET NULL,
    action          VARCHAR(100) NOT NULL,
    entity_type     VARCHAR(50) NOT NULL,
    entity_id       UUID,
    reason          TEXT,
    metadata        JSONB,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 6. INDEXES TỐI ƯU TRUY VẤN
-- ============================================================================

CREATE INDEX idx_groups_search ON study_groups (status, department_id, subject_name);
CREATE INDEX idx_groups_inactivity ON study_groups (status, last_activity_at);
CREATE INDEX idx_memberships_user_active ON group_memberships (user_id, is_active);
CREATE INDEX idx_join_requests_group_status ON join_requests (group_id, status, waitlist_position);
CREATE INDEX idx_messages_group_time ON group_messages (group_id, created_at DESC);
CREATE INDEX idx_reports_queue ON reports (status, department_id, assigned_to);
CREATE INDEX idx_notifications_user_unread ON notifications (user_id, is_read, created_at DESC);

-- ============================================================================
-- 7. DỮ LIỆU CẤU HÌNH MẶC ĐỊNH THEO SRS v0.3
-- ============================================================================

INSERT INTO system_configs (config_key, config_value, description) VALUES
('allowed_email_domains', 'student.hcmus.edu.vn,hcmus.edu.vn', 'Danh sách domain email trường được phép đăng ký (BR-01)'),
('max_active_groups_per_student', '10', 'Số nhóm hoạt động tối đa mỗi sinh viên (BR-03)'),
('default_waitlist_limit', '5', 'Sĩ số tối đa danh sách chờ (OPEN-02)'),
('waitlist_hold_hours', '24', 'Thời gian giữ chỗ khi mời từ danh sách chờ (OPEN-02)'),
('message_delete_window_minutes', '15', 'Thời hạn xóa tin nhắn sau khi gửi (OPEN-01)'),
('file_delete_window_hours', '24', 'Thời hạn xóa tài liệu sau khi tải lên (OPEN-01)'),
('inactivity_warning_days', '14', 'Số ngày không tương tác trước khi cảnh báo (BR-12)'),
('inactivity_archive_grace_days', '7', 'Số ngày ân hạn sau cảnh báo trước khi lưu trữ (BR-12)'),
('archived_retention_days', '90', 'Thời gian lưu trữ nhóm tối thiểu trước khi xóa hẳn (OPEN-12)');
