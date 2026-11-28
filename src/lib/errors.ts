import { tr } from "./i18n";
// One error type for everything the screens show.
// "network" is special: we do NOT know if the server processed the request.

export type AppErrorCode =
  // connection
  | "network"
  // auth / account
  | "not_authenticated"
  | "invalid_credentials"
  | "employee_inactive"
  | "must_change_password"
  | "forbidden"
  // attendance
  | "state_changed"
  | "mode_mismatch"
  | "outside_geofence"
  | "location_required"
  | "location_inaccurate"
  | "rate_limited"
  | "geofence_not_configured"
  | "invalid_input"
  | "clock_changed"
  | "time_unverified"
  | "time_order"
  | "offline_too_old"
  // fingerprint and punch windows (phase 8)
  | "biometric_required"
  | "device_not_registered"
  | "device_already_registered"
  | "biometric_failed"
  | "outside_punch_window"
  | "day_off"
  // fingerprint sign-in (phase 9)
  | "too_many_attempts"
  | "password_required"
  | "biometric_off"
  | "login_disabled"
  // one phone per account (phase 16d)
  | "device_locked"
  | "device_not_bound"
  | "login_again"
  // requests
  | "invalid_dates"
  | "leave_date_not_allowed"
  | "invalid_duration"
  | "crosses_year"
  | "no_working_days"
  | "insufficient_balance"
  | "permission_limit"
  | "overlapping_request"
  | "reason_required"
  | "maternity_female_only"
  // kinds the administration added (phase 24)
  | "custom_kind_not_found"
  | "custom_kind_disabled"
  | "kind_gender_mismatch"
  | "request_not_found"
  | "already_decided"
  | "cannot_decide_own"
  | "permission_type_not_found"
  | "permission_too_long"
  | "outside_window"
  | "not_late"
  | "no_device"
  | "not_your_team"
  | "overlaps_shift"
  | "on_leave"
  | "overlapping_overtime"
  | "overtime_day_limit"
  | "overtime_month_limit"
  | "overtime_not_found"
  | "overtime_started"
  | "overtime_closed"
  // change password
  | "password_too_short"
  | "password_too_long"
  | "password_too_weak"
  | "same_password"
  | "not_required"
  // anything else
  | "unknown";

export class AppError extends Error {
  constructor(public code: AppErrorCode, detail?: string) {
    super(detail ?? code);
    this.name = "AppError";
  }
}

const KNOWN = new Set<AppErrorCode>([
  "not_authenticated", "invalid_credentials", "employee_inactive", "must_change_password", "forbidden",
  "state_changed", "mode_mismatch", "outside_geofence", "location_required", "location_inaccurate", "rate_limited",
  "geofence_not_configured", "invalid_input", "clock_changed", "time_unverified", "time_order", "offline_too_old",
  "invalid_dates", "invalid_duration", "crosses_year", "no_working_days", "insufficient_balance", "permission_limit",
  "overlapping_request", "reason_required", "maternity_female_only", "request_not_found", "already_decided",
  "cannot_decide_own", "permission_type_not_found", "permission_too_long", "outside_window", "not_late", "no_device",
  "not_your_team", "overlaps_shift", "on_leave", "overlapping_overtime", "overtime_day_limit", "overtime_month_limit",
  "overtime_not_found", "overtime_started", "overtime_closed",
  "custom_kind_not_found", "custom_kind_disabled", "kind_gender_mismatch",
  "password_too_short", "password_too_long", "password_too_weak", "same_password", "not_required",
  "biometric_required", "device_not_registered", "device_already_registered", "biometric_failed", "outside_punch_window", "day_off",
  "too_many_attempts", "password_required", "biometric_off", "login_disabled", "leave_date_not_allowed",
  "device_locked", "device_not_bound", "login_again",
]);

export function toKnownCode(value: unknown): AppErrorCode {
  return typeof value === "string" && KNOWN.has(value as AppErrorCode) ? (value as AppErrorCode) : "unknown";
}

export const ERROR_TEXT: Record<AppErrorCode, string> = {
  network:
    tr("لم يصل رد من الخادم. لم نتمكن من التأكد من تسجيل العملية. اضغط «إعادة المحاولة» — لن تُسجَّل العملية مرتين.", "No reply from the server, so we could not confirm it was saved. Tap “Try again” — it will never be recorded twice."),
  not_authenticated: tr("انتهت الجلسة. سجّل الدخول مرة أخرى.", "Your session ended. Sign in again."),
  device_locked: tr("لا يمكنك الدخول من هاتف آخر.", "You cannot sign in from another phone."),
  device_not_bound: tr("هذا الهاتف غير مربوط بحسابك. سجّل الدخول مرة أخرى.", "This phone is not linked to your account. Sign in again."),
  login_again: tr("سجّل الدخول مرة أخرى بكلمة المرور.", "Sign in again with your password."),
  invalid_credentials: tr("البريد الإلكتروني أو كلمة المرور غير صحيحة.", "Wrong email or password."),
  employee_inactive: tr("حسابك غير مفعّل. تواصل مع إدارة شركتك.", "Your account is not active. Contact your company's administration."),
  must_change_password: tr("يجب تغيير كلمة المرور المؤقتة أولًا.", "Change your temporary password first."),
  forbidden: tr("ليست لديك صلاحية لهذه العملية.", "You are not allowed to do this."),
  state_changed: tr("تغيّرت حالة حضورك (ربما من جهاز آخر). تم تحديث الشاشة، تأكد ثم حاول مرة أخرى.", "Your attendance changed (maybe from another device). The screen was refreshed; check it and try again."),
  mode_mismatch: tr("هذا الإجراء غير متاح الآن حسب دوامك. تم تحديث الشاشة.", "This is not available now for your shift. The screen was refreshed."),
  outside_geofence: tr("أنت خارج نطاق مكان العمل المعتمد. لم يتم التسجيل.", "You are outside the approved workplace area. Nothing was recorded."),
  location_required: tr("لم نتمكن من تحديد موقعك، وسياسة شركتك تتطلب الموقع. فعّل خدمة الموقع ثم حاول مرة أخرى.", "We could not get your location, and your company requires it. Turn on location and try again."),
  location_inaccurate: tr("دقة الموقع ضعيفة جدًا للتحقق. انتقل إلى مكان مفتوح وحاول مرة أخرى.", "Your location is too imprecise to check. Move to an open place and try again."),
  rate_limited: tr("محاولات كثيرة خلال وقت قصير. انتظر قليلًا ثم حاول مرة أخرى.", "Too many attempts in a short time. Wait a little and try again."),
  geofence_not_configured: tr("لم يُحدَّد نطاق مكان العمل لحسابك بعد. تواصل مع إدارة شركتك.", "No workplace area is set for your account yet. Contact your company's administration."),
  invalid_input: tr("طلب غير صالح. حدّث الصفحة وحاول مرة أخرى.", "Invalid request. Refresh the page and try again."),
  clock_changed: tr("تغيّرت ساعة الهاتف بعد آخر اتصال بالإنترنت، فلم يُقبل هذا التسجيل. اجعل الوقت على «تلقائي» وتواصل مع الإدارة.", "The phone's clock changed after the last connection, so this punch was not accepted. Set the time to “Automatic” and contact the administration."),
  time_unverified: tr("تعذّر التحقق من وقت هذا التسجيل، فلم يُقبل. تواصل مع الإدارة.", "The time of this punch could not be verified, so it was not accepted. Contact the administration."),
  time_order: tr("وقت هذا التسجيل قبل آخر حركة مسجّلة لك، فلم يُقبل. تواصل مع الإدارة.", "This punch is earlier than your last recorded one, so it was not accepted. Contact the administration."),
  offline_too_old: tr("وصل هذا التسجيل بعد أكثر من 72 ساعة، فلم يُقبل. تواصل مع الإدارة.", "This punch arrived more than 72 hours later, so it was not accepted. Contact the administration."),
  invalid_dates: tr("التاريخ غير صالح. تأكد أن النهاية بعد البداية، وأن التاريخ ليس بعيدًا جدًا في الماضي أو المستقبل.", "Invalid date. Make sure the end is after the start and the date is not too far in the past or future."),
  invalid_duration: tr("مدة الإذن يجب أن تكون بين ربع ساعة و8 ساعات.", "A permission must last between 15 minutes and 8 hours."),
  leave_date_not_allowed: tr("لا يمكن طلب إجازة تبدأ في هذا التاريخ حسب قواعد الشركة. اختر تاريخًا أبعد.", "Company rules do not allow a leave starting on this date. Pick a later date."),
  crosses_year: tr("الإجازة لا يمكن أن تمتد إلى السنة التالية. قسّمها إلى طلبين.", "A leave cannot run into the next year. Split it into two requests."),
  no_working_days: tr("لا توجد أيام عمل في هذه الفترة حسب جدول دوامك.", "There are no working days in this period in your schedule."),
  insufficient_balance: tr("رصيدك لا يكفي لهذه الإجازة (الطلبات المعلّقة محسوبة).", "Your balance is not enough for this leave (pending requests included)."),
  permission_limit: tr("استنفدت عدد المرات المسموح بها لهذا الإذن هذا الشهر (الطلبات المعلّقة محسوبة).", "You have used all the times allowed for this permission this month (pending requests included)."),
  overlapping_request: tr("لديك طلب آخر في نفس الفترة.", "You have another request in the same period."),
  reason_required: tr("اكتب سبب الطلب.", "Write the reason for the request."),
  maternity_female_only: tr("إجازة الوضع غير متاحة لهذا الحساب.", "Maternity leave is not available for this account."),
  custom_kind_not_found: tr("هذا النوع لم يعد متاحاً.", "This type is no longer available."),
  custom_kind_disabled: tr("هذا النوع متوقف حالياً.", "This type is paused for now."),
  kind_gender_mismatch: tr("هذا النوع غير متاح لهذا الحساب.", "This type is not available for this account."),
  request_not_found: tr("الطلب غير موجود أو لم يعد بانتظار قرارك.", "The request does not exist or no longer waits for your decision."),
  already_decided: tr("تم البتّ في هذا الطلب من قبل.", "This request was already decided."),
  cannot_decide_own: tr("لا يمكنك اتخاذ قرار في طلبك أنت.", "You cannot decide on your own request."),
  permission_type_not_found: tr("اختر نوع الإذن.", "Choose the permission type."),
  permission_too_long: tr("مدة الإذن أطول من المسموح لهذا النوع.", "The permission is longer than this type allows."),
  outside_window: tr("لا يمكن طلب هذا النوع من الإذن في هذا اليوم.", "This permission type cannot be requested for this day."),
  not_late: tr("وقت الوصول قبل بداية دوامك، فلا يوجد تأخير.", "The arrival time is before your shift starts, so you were not late."),
  no_device: tr("فعّل الإشعارات على هذا الجهاز أولًا.", "Turn on notifications on this device first."),
  not_your_team: tr("لا يمكنك تكليف هذا الموظف: ليس ضمن فريقك.", "You cannot assign this employee: they are not in your team."),
  overlaps_shift: tr("الوقت يتداخل مع دوامه العادي. العمل الإضافي يكون قبل دوامه أو بعده أو في يوم عطلته.", "The time overlaps their regular shift. Overtime is before or after the shift, or on a day off."),
  on_leave: tr("الموظف في إجازة معتمدة في هذا الوقت.", "The employee has approved leave at this time."),
  overlapping_overtime: tr("لديه في هذا الوقت تكليف آخر أو إذن.", "They have another assignment or a permission at this time."),
  overtime_day_limit: tr("يتجاوز الحد الأقصى للعمل الإضافي في اليوم.", "This exceeds the daily overtime limit."),
  overtime_month_limit: tr("يتجاوز الحد الأقصى للعمل الإضافي في الشهر.", "This exceeds the monthly overtime limit."),
  overtime_not_found: tr("التكليف غير موجود.", "The assignment does not exist."),
  overtime_started: tr("بدأ وقت التكليف، فلا يمكن إلغاؤه.", "The assignment has started, so it cannot be cancelled."),
  overtime_closed: tr("انتهى التكليف أو أُلغي.", "The assignment ended or was cancelled."),
  password_too_short: tr("كلمة المرور يجب أن تكون 8 أحرف على الأقل.", "The password must be at least 8 characters."),
  password_too_long: tr("كلمة المرور طويلة جدًا.", "The password is too long."),
  password_too_weak: tr("كلمة المرور يجب أن تحتوي على حرف ورقم على الأقل.", "The password must contain at least one letter and one digit."),
  same_password: tr("كلمة المرور الجديدة يجب أن تختلف عن المؤقتة.", "The new password must differ from the temporary one."),
  not_required: tr("لا يلزم تغيير كلمة المرور الآن.", "There is no need to change the password now."),
  biometric_required: tr("يجب تأكيد البصمة على الجهاز المسجّل لحسابك. إذا غيّرت هاتفك اطلب من الإدارة إلغاء الجهاز القديم.", "Confirm your fingerprint on the phone registered to your account. If you changed phones, ask the administration to remove the old one."),
  device_not_registered: tr("سجّل بصمتك لهذا الجهاز أولًا.", "Register your fingerprint on this phone first."),
  device_already_registered: tr("يوجد جهاز مسجّل لحسابك. لتسجيل جهاز جديد اطلب من الإدارة إلغاء القديم.", "A phone is already registered to your account. To register a new one, ask the administration to remove the old one."),
  biometric_failed: tr("لم تتم البصمة", "Fingerprint not completed"),
  outside_punch_window: tr("البصم غير متاح الآن.", "Punching is not available now."),
  day_off: tr("اليوم عطلة.", "Today is a day off."),
  too_many_attempts: tr("محاولات كثيرة بالبصمة. انتظر 15 دقيقة، أو ادخل بكلمة المرور.", "Too many fingerprint attempts. Wait 15 minutes, or sign in with your password."),
  password_required: tr("هذا الحساب يدخل بكلمة المرور فقط. ادخل بكلمة المرور.", "This account signs in with a password only. Use your password."),
  biometric_off: tr("الدخول بالبصمة غير مفعّل لشركتك. ادخل بكلمة المرور.", "Fingerprint sign-in is not enabled for your company. Use your password."),
  login_disabled: tr("أوقفتَ الدخول بالبصمة لحسابك. ادخل بكلمة المرور، ويمكنك تشغيله من «حسابي».", "You turned off fingerprint sign-in. Use your password; you can turn it back on in your profile."),
  unknown: tr("حدث خطأ غير متوقع. حاول مرة أخرى، وإذا تكرر تواصل مع الإدارة.", "Something went wrong. Try again, and if it happens again contact the administration."),
};
