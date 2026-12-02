# Forgotten check-in: remind the employee, then show HR — design

Date: 2026-12-02 · Owner: Omar · Status: approved by Omar («نعم», 2026-12-02) · (rewritten after a workspace loss; same content)

## Intent
> «اريد ان تظهر البصمات المنسية في المراجعة بعد مثلا نصف ساعة من بداية الدوام، الهدف يقوم الموارد البشرية بمتابع لوحة الادارة وتنبيه
> الموظف الناسي للحصول على الوقت الحقيقي لأنه كلما ابتعدت المدة صعب تذكر الوقت بسهولة.» Omar chose option B.

Why: the further from the morning a forgotten punch is fixed, the less true the recorded time.

## Facts (production, 2026-12-02)
67 active employees, 66 with a schedule, 6 punched in the last 14 days, 7 with push on. Grace 15 min; check-in window +180 min.
Phase 23 (forgotten punches) written and tested, not applied; panel 12.20+ already shows its list.

## Goals
1. Line 1 (no human work): push «لم تسجّل حضورك بعد» at shift start + A (company setting, default 20).
2. Line 2 (HR): phase 23 list from shift start + B (default 30) instead of the grace.
3. Only people who use the app (a movement ever, a bound phone, a fingerprint or a push subscription).
4. The server closes forgotten check-outs of every company every 10 minutes.

## Non-goals / anti-goals
No push to HR; no late check-out push; no change to lateness, grace or deductions. A list nobody reads; a reminder to someone on
leave, holiday, day off or already in; a manual check-in that looks like a real punch.

## Approaches
A: phase 23 as is (delay = grace, everyone) · **B (chosen)**: push then list, app users only · C: push to HR (noisy).

## The how (as built)
Migration phase 29 (+ rollback, tests): `companies.missing_remind_min` / `missing_review_min` (5 ≤ A ≤ B ≤ 180);
`private.uses_app`; `private.missing_checkins` (delay B, app users); `private.enqueue_late_checkin_reminders` (same conditions as the
morning reminder, once a day, 15-minute window, kind `reminder_late`); `private.close_all_forgotten_sessions`; `private.push_tick` runs
both, each in its own sub-transaction; `admin_get_missing_alerts` (every admin level) / `admin_set_missing_alerts` (owner, audited).
Production order: phase 23 first, then 29. App: one line under the check-in reminder. Panel 12.30: card «البصمات المنسية».

## A distinctive sound (asked with the approval)
Not possible for web push: the web standard has no custom sound, iOS web-app notifications have no sound setting, and Chrome on Android 8+
ignores a per-notification vibration pattern (sound and vibration belong to the Android notification channel). Only a native wrapper (an
Android app around the site, published in Google Play) can own a channel with its own sound. Not built; offered to Omar as a separate project.
