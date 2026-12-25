export const CATALOG_VERSION = 1 as const;
export const INCLUDES = [{ name: "common", version: 20 }] as const;

export const FirstOpenKind = ["fresh", "upgraded"] as const;
export type FirstOpenKind = (typeof FirstOpenKind)[number];
export const ScreenName = ["onboarding", "paywall", "settings", "notices", "home", "entry"] as const;
export type ScreenName = (typeof ScreenName)[number];
export const TapTarget = ["close", "continue", "purchase", "restore", "review", "share"] as const;
export type TapTarget = (typeof TapTarget)[number];
export const OnboardingStep = ["paywall"] as const;
export type OnboardingStep = (typeof OnboardingStep)[number];
export const SignInProvider = ["apple", "google", "anonymous", "email", "other"] as const;
export type SignInProvider = (typeof SignInProvider)[number];
export const SignInSource = ["onboarding", "settings", "gate"] as const;
export type SignInSource = (typeof SignInSource)[number];
export const PaywallSource = ["onboarding", "settings", "limit", "entry_limit"] as const;
export type PaywallSource = (typeof PaywallSource)[number];
export const PaywallGate = ["purchase", "none"] as const;
export type PaywallGate = (typeof PaywallGate)[number];
export const PaywallCloseButton = ["always", "never", "if_follow_up"] as const;
export type PaywallCloseButton = (typeof PaywallCloseButton)[number];
export const Variant = ["cards", "plain"] as const;
export type Variant = (typeof Variant)[number];
export const PaywallLoadResult = ["ok", "unavailable"] as const;
export type PaywallLoadResult = (typeof PaywallLoadResult)[number];
export const PaywallSection = ["benefits", "plans", "comparison"] as const;
export type PaywallSection = (typeof PaywallSection)[number];
export const PlanPeriod = ["yearly", "monthly", "weekly", "lifetime"] as const;
export type PlanPeriod = (typeof PlanPeriod)[number];
export const PurchaseResult = ["purchased", "cancelled", "pending", "failed"] as const;
export type PurchaseResult = (typeof PurchaseResult)[number];
export const PaywallCloseResult = ["purchased", "restored", "dismissed"] as const;
export type PaywallCloseResult = (typeof PaywallCloseResult)[number];
export const PaywallCloseVia = ["close_button", "later", "continue_free", "auto", "swipe_down"] as const;
export type PaywallCloseVia = (typeof PaywallCloseVia)[number];
export const RestoreSource = ["paywall", "settings"] as const;
export type RestoreSource = (typeof RestoreSource)[number];
export const RestoreResult = ["restored", "nothing_to_restore", "failed"] as const;
export type RestoreResult = (typeof RestoreResult)[number];
export const ReviewMomentName = ["after_notice"] as const;
export type ReviewMomentName = (typeof ReviewMomentName)[number];
export const NoticeKind = ["announcement", "feature", "maintenance", "support_reply"] as const;
export type NoticeKind = (typeof NoticeKind)[number];
export const NoticeSurface = ["list", "card"] as const;
export type NoticeSurface = (typeof NoticeSurface)[number];
export const NoticeOpenSource = ["list", "card", "push"] as const;
export type NoticeOpenSource = (typeof NoticeOpenSource)[number];
export const NoticeLinkKind = ["route", "url"] as const;
export type NoticeLinkKind = (typeof NoticeLinkKind)[number];
export const AssignmentSource = ["app_transaction", "android_id", "install_id"] as const;
export type AssignmentSource = (typeof AssignmentSource)[number];
export const ExposureSurface = ["param", "screen", "price"] as const;
export type ExposureSurface = (typeof ExposureSurface)[number];
export const ConfigRejectedReason = ["parse_error", "schema_too_new", "invalid", "type_mismatch", "bad_signature"] as const;
export type ConfigRejectedReason = (typeof ConfigRejectedReason)[number];
export const CampaignSide = ["treatment", "holdout"] as const;
export type CampaignSide = (typeof CampaignSide)[number];
export const CampaignSkipReason = ["busy", "lower_priority", "missing_locale", "image_not_ready", "fact_unavailable", "withdrawn", "count_not_ready", "moved_on", "screen_missing", "limited_max_per_session", "limited_max_per_day", "limited_min_minutes_between"] as const;
export type CampaignSkipReason = (typeof CampaignSkipReason)[number];
export const CampaignRejectReason = ["parse_error", "schema_too_new", "invalid", "unknown_placement", "unknown_action", "unknown_asset", "unknown_fact", "unknown_operator", "unknown_target", "missing_value", "unknown_value", "type_mismatch", "unknown_screen", "bad_signature"] as const;
export type CampaignRejectReason = (typeof CampaignRejectReason)[number];
export const CampaignsLoadResult = ["fetched", "not_modified", "cached", "none"] as const;
export type CampaignsLoadResult = (typeof CampaignsLoadResult)[number];
export const CampaignPresentedRender = ["prepared", "opened", "fallback"] as const;
export type CampaignPresentedRender = (typeof CampaignPresentedRender)[number];
export const CampaignPresentedMiss = ["none", "key_mismatch", "evicted", "stale_set", "failed", "not_prepared"] as const;
export type CampaignPresentedMiss = (typeof CampaignPresentedMiss)[number];
export const CampaignPresentedFallback = ["not_ready", "failed", "no_presenter"] as const;
export type CampaignPresentedFallback = (typeof CampaignPresentedFallback)[number];
export const CampaignTapTarget = ["action", "link"] as const;
export type CampaignTapTarget = (typeof CampaignTapTarget)[number];
export const CampaignDismissVia = ["secondary", "close_button", "swipe_down", "outside"] as const;
export type CampaignDismissVia = (typeof CampaignDismissVia)[number];
export const CampaignActionResult = ["completed", "failed", "cancelled"] as const;
export type CampaignActionResult = (typeof CampaignActionResult)[number];
export const RemoteScreenCloseHow = ["close_button", "swipe", "action", "purchased"] as const;
export type RemoteScreenCloseHow = (typeof RemoteScreenCloseHow)[number];
export const RemoteScreenFailure = ["host_too_old", "bundle_missing", "hash_mismatch", "timeout", "bridge_error", "no_products"] as const;
export type RemoteScreenFailure = (typeof RemoteScreenFailure)[number];
export const PaywallOutcome = ["entitled", "purchased", "restored", "closed", "skipped"] as const;
export type PaywallOutcome = (typeof PaywallOutcome)[number];
export const PurchaseRestoreResult = ["restored", "nothing", "failed"] as const;
export type PurchaseRestoreResult = (typeof PurchaseRestoreResult)[number];
export const PurchaseRejectedStore = ["app_store", "play_store"] as const;
export type PurchaseRejectedStore = (typeof PurchaseRejectedStore)[number];
export const EntitlementStatus = ["active", "grace", "billing_retry", "expired", "revoked", "none"] as const;
export type EntitlementStatus = (typeof EntitlementStatus)[number];
export const EntitlementSource = ["store", "grant", "override", "local"] as const;
export type EntitlementSource = (typeof EntitlementSource)[number];
export const PurchasePlan = ["annual", "monthly", "weekly", "lifetime", "pass"] as const;
export type PurchasePlan = (typeof PurchasePlan)[number];
export const DebugMenuVia = ["shake", "tap", "link", "launch"] as const;
export type DebugMenuVia = (typeof DebugMenuVia)[number];
export const DebugOverrideKind = ["entitlement", "purchase", "clock", "experiment", "source"] as const;
export type DebugOverrideKind = (typeof DebugOverrideKind)[number];
export const SdkMisconfiguredReason = ["signing_keys_missing"] as const;
export type SdkMisconfiguredReason = (typeof SdkMisconfiguredReason)[number];
export const MediaFailedReason = ["unknown_key", "no_variant", "download_failed", "hash_mismatch", "not_entitled", "kind_mismatch"] as const;
export type MediaFailedReason = (typeof MediaFailedReason)[number];
export const LinkOpenedKind = ["short", "store_page", "app", "deferred"] as const;
export type LinkOpenedKind = (typeof LinkOpenedKind)[number];
export const ActionOutcome = ["done", "blocked", "failed"] as const;
export type ActionOutcome = (typeof ActionOutcome)[number];
export const StartupStageResult = ["ok", "timeout", "failed"] as const;
export type StartupStageResult = (typeof StartupStageResult)[number];

export const EVENTS = {
  first_open: {
    kind: "outcome", dedup: "install", origin: "common", sentBy: "package",
    parameters: {
      kind: { type: "enum", origin: "common", values: FirstOpenKind, extensible: true },
    },
  },
  internal_device: {
    kind: "outcome", dedup: "install", origin: "common", sentBy: "package",
    parameters: {},
  },
  session_started: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      cold: { type: "flag", origin: "common" },
      session_number: { type: "count", origin: "common" },
      minutes_since_last: { type: "count", origin: "common", optional: true },
    },
  },
  screen_viewed: {
    kind: "screen", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      screen: { type: "enum", origin: "common", values: ScreenName, extensible: true },
    },
  },
  tapped: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      target: { type: "enum", origin: "common", values: TapTarget, extensible: true },
      screen: { type: "enum", origin: "common", values: ScreenName, extensible: true },
    },
  },
  onboarding_step: {
    kind: "screen", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      step: { type: "enum", origin: "common", values: OnboardingStep, extensible: true },
      index: { type: "count", origin: "common" },
      flow: { type: "token", origin: "common", optional: true, pattern: "[A-Za-z0-9_.-]{1,64}", maxLength: 64 },
    },
  },
  onboarding_completed: {
    kind: "outcome", dedup: "install", origin: "common", sentBy: "app",
    parameters: {
      flow: { type: "token", origin: "common", optional: true, pattern: "[A-Za-z0-9_.-]{1,64}", maxLength: 64 },
      steps: { type: "count", origin: "common" },
    },
  },
  signed_in: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      provider: { type: "enum", origin: "common", values: SignInProvider, extensible: true },
      source: { type: "enum", origin: "common", values: SignInSource, extensible: true },
    },
  },
  experiment_assigned: {
    kind: "outcome", dedup: "install", origin: "common", sentBy: "app",
    parameters: {
      experiment: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      arm: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
    },
  },
  paywall_shown: {
    kind: "impression", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: PaywallSource, extensible: true },
      pw_id: { type: "token", origin: "common", pattern: "[a-f0-9]{8}", maxLength: 64 },
      nth: { type: "bucket", origin: "common", edges: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11], values: ["0", "1_1", "2_2", "3_3", "4_4", "5_5", "6_6", "7_7", "8_8", "9_9", "10_10", "11_plus"] },
      placement: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      gate: { type: "enum", origin: "common", optional: true, values: PaywallGate, extensible: true },
      close_button: { type: "enum", origin: "common", optional: true, values: PaywallCloseButton, extensible: true },
      flow_step: { type: "token", origin: "common", optional: true, pattern: "[a-z][a-z0-9_]{0,31}", maxLength: 64 },
      variant: { type: "enum", origin: "app", values: Variant, extensible: false },
    },
  },
  paywall_loaded: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: PaywallSource, extensible: true },
      pw_id: { type: "token", origin: "common", pattern: "[a-f0-9]{8}", maxLength: 64 },
      result: { type: "enum", origin: "common", values: PaywallLoadResult, extensible: true },
      load_s: { type: "number", origin: "common" },
    },
  },
  paywall_scrolled: {
    kind: "impression", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: PaywallSource, extensible: true },
      pw_id: { type: "token", origin: "common", pattern: "[a-f0-9]{8}", maxLength: 64 },
      section: { type: "enum", origin: "common", values: PaywallSection, extensible: true },
    },
  },
  paywall_plan_selected: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: PaywallSource, extensible: true },
      pw_id: { type: "token", origin: "common", pattern: "[a-f0-9]{8}", maxLength: 64 },
      to: { type: "enum", origin: "common", values: PlanPeriod, extensible: true },
    },
  },
  paywall_purchase_tapped: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: PaywallSource, extensible: true },
      pw_id: { type: "token", origin: "common", pattern: "[a-f0-9]{8}", maxLength: 64 },
      product: { type: "enum", origin: "common", values: PlanPeriod, extensible: true },
      open_s: { type: "count", origin: "common" },
      placement: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      gate: { type: "enum", origin: "common", optional: true, values: PaywallGate, extensible: true },
      close_button: { type: "enum", origin: "common", optional: true, values: PaywallCloseButton, extensible: true },
      flow_step: { type: "token", origin: "common", optional: true, pattern: "[a-z][a-z0-9_]{0,31}", maxLength: 64 },
    },
  },
  paywall_purchase_result: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: PaywallSource, extensible: true },
      pw_id: { type: "token", origin: "common", pattern: "[a-f0-9]{8}", maxLength: 64 },
      product: { type: "enum", origin: "common", values: PlanPeriod, extensible: true },
      result: { type: "enum", origin: "common", values: PurchaseResult, extensible: true },
      sheet_s: { type: "count", origin: "common" },
      placement: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      gate: { type: "enum", origin: "common", optional: true, values: PaywallGate, extensible: true },
      close_button: { type: "enum", origin: "common", optional: true, values: PaywallCloseButton, extensible: true },
      flow_step: { type: "token", origin: "common", optional: true, pattern: "[a-z][a-z0-9_]{0,31}", maxLength: 64 },
    },
  },
  paywall_backgrounded: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: PaywallSource, extensible: true },
      pw_id: { type: "token", origin: "common", pattern: "[a-f0-9]{8}", maxLength: 64 },
      open_s: { type: "count", origin: "common" },
    },
  },
  paywall_closed: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: PaywallSource, extensible: true },
      pw_id: { type: "token", origin: "common", pattern: "[a-f0-9]{8}", maxLength: 64 },
      result: { type: "enum", origin: "common", values: PaywallCloseResult, extensible: true },
      via: { type: "enum", origin: "common", values: PaywallCloseVia, extensible: true },
      product: { type: "enum", origin: "common", optional: true, values: PlanPeriod, extensible: true },
      open_s: { type: "count", origin: "common" },
      placement: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      gate: { type: "enum", origin: "common", optional: true, values: PaywallGate, extensible: true },
      close_button: { type: "enum", origin: "common", optional: true, values: PaywallCloseButton, extensible: true },
      flow_step: { type: "token", origin: "common", optional: true, pattern: "[a-z][a-z0-9_]{0,31}", maxLength: 64 },
    },
  },
  purchase_completed: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: PaywallSource, extensible: true },
      pw_id: { type: "token", origin: "common", pattern: "[a-f0-9]{8}", maxLength: 64 },
      product: { type: "enum", origin: "common", values: PlanPeriod, extensible: true },
    },
  },
  restore_completed: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      source: { type: "enum", origin: "common", values: RestoreSource, extensible: true },
      result: { type: "enum", origin: "common", values: RestoreResult, extensible: true },
    },
  },
  review_requested: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "app",
    parameters: {
      moment: { type: "enum", origin: "common", values: ReviewMomentName, extensible: true },
    },
  },
  notice_shown: {
    kind: "impression", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      notice: { type: "token", origin: "common", pattern: "[a-z0-9_-]{1,64}", maxLength: 64 },
      kind: { type: "enum", origin: "common", values: NoticeKind, extensible: false },
      surface: { type: "enum", origin: "common", values: NoticeSurface, extensible: false },
    },
  },
  notice_opened: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      notice: { type: "token", origin: "common", pattern: "[a-z0-9_-]{1,64}", maxLength: 64 },
      kind: { type: "enum", origin: "common", values: NoticeKind, extensible: false },
      from: { type: "enum", origin: "common", values: NoticeOpenSource, extensible: false },
    },
  },
  notice_link_tapped: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      notice: { type: "token", origin: "common", pattern: "[a-z0-9_-]{1,64}", maxLength: 64 },
      kind: { type: "enum", origin: "common", values: NoticeKind, extensible: false },
      link: { type: "enum", origin: "common", values: NoticeLinkKind, extensible: false },
    },
  },
  experiment_exposed: {
    kind: "impression", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      experiment: { type: "token", origin: "common", pattern: "[a-z0-9-]{3,40}", maxLength: 64 },
      variant: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      layer: { type: "token", origin: "common", pattern: "[a-z0-9_-]{1,40}", maxLength: 64 },
      key: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}(\\.[a-z0-9_]{1,40}){0,3}", maxLength: 64 },
      set_version: { type: "count", origin: "common" },
      propensity: { type: "number", origin: "common" },
      policy_version: { type: "count", origin: "common" },
      assignment_source: { type: "enum", origin: "common", values: AssignmentSource, extensible: false },
      surface: { type: "enum", origin: "common", values: ExposureSurface, extensible: false },
    },
  },
  config_rejected: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      key: { type: "token", origin: "common", pattern: "(_set|_experiment:[a-z0-9-]{3,40}|[a-z0-9_]{1,40}(\\.[a-z0-9_]{1,40}){0,3})", maxLength: 64 },
      reason: { type: "enum", origin: "common", values: ConfigRejectedReason, extensible: false },
      set_version: { type: "count", origin: "common" },
    },
  },
  campaign_eligible: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      set_version: { type: "count", origin: "common" },
      trigger: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      side: { type: "enum", origin: "common", values: CampaignSide, extensible: false },
      propensity: { type: "number", origin: "common" },
      policy_version: { type: "count", origin: "common" },
    },
  },
  campaign_skipped: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      set_version: { type: "count", origin: "common" },
      trigger: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      reason: { type: "enum", origin: "common", values: CampaignSkipReason, extensible: false },
    },
  },
  campaign_rejected: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      set_version: { type: "count", origin: "common" },
      reason: { type: "enum", origin: "common", values: CampaignRejectReason, extensible: false },
    },
  },
  campaigns_stale: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      set_version: { type: "count", origin: "common" },
      hours: { type: "count", origin: "common" },
    },
  },
  campaigns_loaded: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      set_version: { type: "count", origin: "common" },
      result: { type: "enum", origin: "common", values: CampaignsLoadResult, extensible: false },
      age_seconds: { type: "count", origin: "common" },
    },
  },
  campaign_shown: {
    kind: "impression", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      set_version: { type: "count", origin: "common" },
      trigger: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      placement: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
    },
  },
  campaign_presented: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      set_version: { type: "count", origin: "common" },
      trigger: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      placement: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      screen: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,60}", maxLength: 64 },
      render: { type: "enum", origin: "common", values: CampaignPresentedRender, extensible: false },
      miss: { type: "enum", origin: "common", values: CampaignPresentedMiss, extensible: false },
      fallback_reason: { type: "enum", origin: "common", optional: true, values: CampaignPresentedFallback, extensible: false },
      facts_ms: { type: "count", origin: "common", optional: true },
      register_ms: { type: "count", origin: "common" },
      decide_ms: { type: "count", origin: "common" },
      ready_ms: { type: "count", origin: "common", optional: true },
      present_ms: { type: "count", origin: "common", optional: true },
      presented_ms: { type: "count", origin: "common", optional: true },
    },
  },
  campaign_tapped: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      set_version: { type: "count", origin: "common" },
      trigger: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      target: { type: "enum", origin: "common", values: CampaignTapTarget, extensible: false },
    },
  },
  campaign_dismissed: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      set_version: { type: "count", origin: "common" },
      trigger: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      via: { type: "enum", origin: "common", values: CampaignDismissVia, extensible: false },
    },
  },
  campaign_action_completed: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      set_version: { type: "count", origin: "common" },
      trigger: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      action: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      result: { type: "enum", origin: "common", values: CampaignActionResult, extensible: false },
    },
  },
  screen_shown: {
    kind: "impression", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      screen: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,60}", maxLength: 64 },
      sha256: { type: "token", origin: "common", pattern: "[0-9a-f]{64}", maxLength: 64 },
      placement: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      price_tier: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      ready_ms: { type: "count", origin: "common" },
      set_version: { type: "count", origin: "common" },
      prepare_ms: { type: "count", origin: "common", optional: true },
      webview_ms: { type: "count", origin: "common", optional: true },
      page_ms: { type: "count", origin: "common", optional: true },
      bridge_ms: { type: "count", origin: "common", optional: true },
      warm: { type: "flag", origin: "common", optional: true },
      prepared: { type: "flag", origin: "common", optional: true },
    },
  },
  screen_action: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      screen: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,60}", maxLength: 64 },
      action: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
    },
  },
  screen_closed: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      screen: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,60}", maxLength: 64 },
      seconds: { type: "number", origin: "common" },
      how: { type: "enum", origin: "common", values: RemoteScreenCloseHow, extensible: false },
    },
  },
  screen_failed: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      screen: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,60}", maxLength: 64 },
      reason: { type: "enum", origin: "common", values: RemoteScreenFailure, extensible: false },
    },
  },
  paywall_declined: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      placement: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      campaign: { type: "token", origin: "common", optional: true, pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      screen: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_]{1,60}", maxLength: 64 },
      plan_selected: { type: "flag", origin: "common" },
      seconds: { type: "number", origin: "common" },
      via: { type: "enum", origin: "common", optional: true, values: PaywallCloseVia, extensible: true },
    },
  },
  paywall_purchase_abandoned: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      placement: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      campaign: { type: "token", origin: "common", optional: true, pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      screen: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_]{1,60}", maxLength: 64 },
      product: { type: "enum", origin: "common", values: PlanPeriod, extensible: true },
    },
  },
  paywall_purchase_failed: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      placement: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      campaign: { type: "token", origin: "common", optional: true, pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      screen: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_]{1,60}", maxLength: 64 },
      product: { type: "enum", origin: "common", values: PlanPeriod, extensible: true },
    },
  },
  paywall_step_shown: {
    kind: "impression", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      placement: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      flow_step: { type: "token", origin: "common", pattern: "[a-z][a-z0-9_]{0,31}", maxLength: 64 },
      screen: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,60}", maxLength: 64 },
      from_step: { type: "token", origin: "common", optional: true, pattern: "[a-z][a-z0-9_]{0,31}", maxLength: 64 },
      via: { type: "token", origin: "common", optional: true, pattern: "[a-z][a-z0-9_]{0,31}", maxLength: 64 },
    },
  },
  paywall_gate_resolved: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      placement: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      campaign: { type: "token", origin: "common", optional: true, pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      outcome: { type: "enum", origin: "common", values: PaywallOutcome, extensible: false },
      feature_called: { type: "flag", origin: "common" },
      ms: { type: "count", origin: "common" },
    },
  },
  purchase_restored: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      result: { type: "enum", origin: "common", values: PurchaseRestoreResult, extensible: false },
      count: { type: "count", origin: "common" },
      failure: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
    },
  },
  purchase_rejected: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      store: { type: "enum", origin: "common", values: PurchaseRejectedStore, extensible: false },
      product_id: { type: "token", origin: "common", pattern: "[A-Za-z0-9._:-]{1,64}", maxLength: 64 },
      reason: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
    },
  },
  entitlement_changed: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      from: { type: "flag", origin: "common" },
      to: { type: "flag", origin: "common" },
      state: { type: "enum", origin: "common", values: EntitlementStatus, extensible: false },
      source: { type: "enum", origin: "common", values: EntitlementSource, extensible: false },
      plan: { type: "enum", origin: "common", optional: true, values: PurchasePlan, extensible: false },
    },
  },
  offer_window_started: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      offer: { type: "token", origin: "common", pattern: "[a-z][a-z0-9_]{0,39}", maxLength: 64 },
      ends_at: { type: "number", origin: "common" },
      campaign: { type: "token", origin: "common", pattern: "_set|_invalid|[a-z0-9-]{3,40}", maxLength: 64 },
      flow_step: { type: "token", origin: "common", pattern: "[a-z][a-z0-9_]{0,31}", maxLength: 64 },
    },
  },
  debug_menu_opened: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      via: { type: "enum", origin: "common", values: DebugMenuVia, extensible: false },
    },
  },
  debug_override_changed: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      kind: { type: "enum", origin: "common", values: DebugOverrideKind, extensible: false },
      value: { type: "token", origin: "common", pattern: "[A-Za-z0-9_.:+-]{1,200}", maxLength: 64 },
    },
  },
  debug_reset: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      id: { type: "token", origin: "common", pattern: "[a-z][a-z0-9_.]{0,63}", maxLength: 64 },
    },
  },
  debug_scenario_applied: {
    kind: "interaction", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      id: { type: "token", origin: "common", pattern: "[a-z][a-z0-9_.]{0,63}", maxLength: 64 },
    },
  },
  sdk_start: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      sdk: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      ms: { type: "count", origin: "common" },
    },
  },
  sdk_misconfigured: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      sdk: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}", maxLength: 64 },
      reason: { type: "enum", origin: "common", values: SdkMisconfiguredReason, extensible: false },
    },
  },
  media_failed: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      key: { type: "token", origin: "common", pattern: "[a-z0-9_]{1,40}(\\.[a-z0-9_]{1,40}){0,3}", maxLength: 64 },
      reason: { type: "enum", origin: "common", values: MediaFailedReason, extensible: false },
      catalog_version: { type: "count", origin: "common" },
    },
  },
  app_updated: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      from_version: { type: "token", origin: "common", pattern: "[0-9]+(\\.[0-9]+){1,2}", maxLength: 64 },
      to_version: { type: "token", origin: "common", pattern: "[0-9]+(\\.[0-9]+){1,2}", maxLength: 64 },
    },
  },
  link_opened: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      kind: { type: "enum", origin: "common", values: LinkOpenedKind, extensible: false },
      target: { type: "token", origin: "common", optional: true, pattern: "[a-z][a-z0-9-]{1,63}", maxLength: 64 },
      campaign: { type: "token", origin: "common", optional: true, pattern: "[a-z0-9_-]{1,64}", maxLength: 64 },
      code: { type: "token", origin: "common", optional: true, pattern: "[A-Za-z0-9]{8}|[A-Za-z0-9]{16}|[a-z0-9][a-z0-9-]{1,39}", maxLength: 64 },
      route: { type: "token", origin: "common", optional: true, pattern: "[a-z][a-z0-9_]{0,47}", maxLength: 64 },
      unknown_route: { type: "flag", origin: "common", optional: true },
    },
  },
  link_paste_offered: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {},
  },
  link_paste_tapped: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      matched: { type: "flag", origin: "common" },
    },
  },
  action_result: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      action: { type: "token", origin: "common", pattern: "[a-z][a-z0-9_]{0,39}", maxLength: 40 },
      result: { type: "enum", origin: "common", values: ActionOutcome, extensible: false },
      reason: { type: "token", origin: "common", optional: true, pattern: "[a-z][a-z0-9_]{0,39}", maxLength: 40 },
      ms: { type: "count", origin: "common" },
    },
  },
  startup_stage: {
    kind: "outcome", dedup: "always", origin: "common", sentBy: "sdk",
    parameters: {
      stage: { type: "token", origin: "common", pattern: "[a-z][a-z0-9_]{0,39}", maxLength: 40 },
      result: { type: "enum", origin: "common", values: StartupStageResult, extensible: false },
      ms: { type: "count", origin: "common" },
    },
  },
  entry_saved: {
    kind: "outcome", dedup: "always", origin: "app", sentBy: "app",
    parameters: {
      screen: { type: "enum", origin: "app", values: ScreenName, extensible: true },
      words: { type: "bucket", origin: "app", edges: [1, 50, 200], values: ["0", "1_49", "50_199", "200_plus"] },
      streak: { type: "bucket", origin: "app", optional: true, edges: [1, 2, 10], values: ["0", "1", "2_9", "10+"] },
    },
  },
} as const;

export type EventName = keyof typeof EVENTS;
export const EVENT_NAMES = Object.keys(EVENTS) as EventName[];
export const COMMON_EVENT_NAMES = ["first_open", "internal_device", "session_started", "screen_viewed", "tapped", "onboarding_step", "onboarding_completed", "signed_in", "experiment_assigned", "paywall_shown", "paywall_loaded", "paywall_scrolled", "paywall_plan_selected", "paywall_purchase_tapped", "paywall_purchase_result", "paywall_backgrounded", "paywall_closed", "purchase_completed", "restore_completed", "review_requested", "notice_shown", "notice_opened", "notice_link_tapped", "experiment_exposed", "config_rejected", "campaign_eligible", "campaign_skipped", "campaign_rejected", "campaigns_stale", "campaigns_loaded", "campaign_shown", "campaign_presented", "campaign_tapped", "campaign_dismissed", "campaign_action_completed", "screen_shown", "screen_action", "screen_closed", "screen_failed", "paywall_declined", "paywall_purchase_abandoned", "paywall_purchase_failed", "paywall_step_shown", "paywall_gate_resolved", "purchase_restored", "purchase_rejected", "entitlement_changed", "offer_window_started", "debug_menu_opened", "debug_override_changed", "debug_reset", "debug_scenario_applied", "sdk_start", "sdk_misconfigured", "media_failed", "app_updated", "link_opened", "link_paste_offered", "link_paste_tapped", "action_result", "startup_stage"] as const satisfies readonly EventName[];
export type CommonEventName = (typeof COMMON_EVENT_NAMES)[number];

export interface EventProps {
  first_open: { kind: FirstOpenKind };
  internal_device: Record<string, never>;
  session_started: { cold: boolean; session_number: number; minutes_since_last?: number };
  screen_viewed: { screen: ScreenName };
  tapped: { target: TapTarget; screen: ScreenName };
  onboarding_step: { step: OnboardingStep; index: number; flow?: string };
  onboarding_completed: { flow?: string; steps: number };
  signed_in: { provider: SignInProvider; source: SignInSource };
  experiment_assigned: { experiment: string; arm: string };
  paywall_shown: { source: PaywallSource; pw_id: string; nth: "0" | "1_1" | "2_2" | "3_3" | "4_4" | "5_5" | "6_6" | "7_7" | "8_8" | "9_9" | "10_10" | "11_plus"; placement?: string; gate?: PaywallGate; close_button?: PaywallCloseButton; flow_step?: string; variant: Variant };
  paywall_loaded: { source: PaywallSource; pw_id: string; result: PaywallLoadResult; load_s: number };
  paywall_scrolled: { source: PaywallSource; pw_id: string; section: PaywallSection };
  paywall_plan_selected: { source: PaywallSource; pw_id: string; to: PlanPeriod };
  paywall_purchase_tapped: { source: PaywallSource; pw_id: string; product: PlanPeriod; open_s: number; placement?: string; gate?: PaywallGate; close_button?: PaywallCloseButton; flow_step?: string };
  paywall_purchase_result: { source: PaywallSource; pw_id: string; product: PlanPeriod; result: PurchaseResult; sheet_s: number; placement?: string; gate?: PaywallGate; close_button?: PaywallCloseButton; flow_step?: string };
  paywall_backgrounded: { source: PaywallSource; pw_id: string; open_s: number };
  paywall_closed: { source: PaywallSource; pw_id: string; result: PaywallCloseResult; via: PaywallCloseVia; product?: PlanPeriod; open_s: number; placement?: string; gate?: PaywallGate; close_button?: PaywallCloseButton; flow_step?: string };
  purchase_completed: { source: PaywallSource; pw_id: string; product: PlanPeriod };
  restore_completed: { source: RestoreSource; result: RestoreResult };
  review_requested: { moment: ReviewMomentName };
  notice_shown: { notice: string; kind: NoticeKind; surface: NoticeSurface };
  notice_opened: { notice: string; kind: NoticeKind; from: NoticeOpenSource };
  notice_link_tapped: { notice: string; kind: NoticeKind; link: NoticeLinkKind };
  experiment_exposed: { experiment: string; variant: string; layer: string; key: string; set_version: number; propensity: number; policy_version: number; assignment_source: AssignmentSource; surface: ExposureSurface };
  config_rejected: { key: string; reason: ConfigRejectedReason; set_version: number };
  campaign_eligible: { campaign: string; set_version: number; trigger: string; side: CampaignSide; propensity: number; policy_version: number };
  campaign_skipped: { campaign: string; set_version: number; trigger: string; reason: CampaignSkipReason };
  campaign_rejected: { campaign: string; set_version: number; reason: CampaignRejectReason };
  campaigns_stale: { set_version: number; hours: number };
  campaigns_loaded: { set_version: number; result: CampaignsLoadResult; age_seconds: number };
  campaign_shown: { campaign: string; set_version: number; trigger: string; placement: string };
  campaign_presented: { campaign: string; set_version: number; trigger: string; placement: string; screen: string; render: CampaignPresentedRender; miss: CampaignPresentedMiss; fallback_reason?: CampaignPresentedFallback; facts_ms?: number; register_ms: number; decide_ms: number; ready_ms?: number; present_ms?: number; presented_ms?: number };
  campaign_tapped: { campaign: string; set_version: number; trigger: string; target: CampaignTapTarget };
  campaign_dismissed: { campaign: string; set_version: number; trigger: string; via: CampaignDismissVia };
  campaign_action_completed: { campaign: string; set_version: number; trigger: string; action: string; result: CampaignActionResult };
  screen_shown: { screen: string; sha256: string; placement: string; campaign: string; price_tier?: string; ready_ms: number; set_version: number; prepare_ms?: number; webview_ms?: number; page_ms?: number; bridge_ms?: number; warm?: boolean; prepared?: boolean };
  screen_action: { screen: string; action: string };
  screen_closed: { screen: string; seconds: number; how: RemoteScreenCloseHow };
  screen_failed: { screen: string; reason: RemoteScreenFailure };
  paywall_declined: { placement: string; campaign?: string; screen?: string; plan_selected: boolean; seconds: number; via?: PaywallCloseVia };
  paywall_purchase_abandoned: { placement: string; campaign?: string; screen?: string; product: PlanPeriod };
  paywall_purchase_failed: { placement: string; campaign?: string; screen?: string; product: PlanPeriod };
  paywall_step_shown: { campaign: string; placement: string; flow_step: string; screen: string; from_step?: string; via?: string };
  paywall_gate_resolved: { placement: string; campaign?: string; outcome: PaywallOutcome; feature_called: boolean; ms: number };
  purchase_restored: { result: PurchaseRestoreResult; count: number; failure?: string };
  purchase_rejected: { store: PurchaseRejectedStore; product_id: string; reason: string };
  entitlement_changed: { from: boolean; to: boolean; state: EntitlementStatus; source: EntitlementSource; plan?: PurchasePlan };
  offer_window_started: { offer: string; ends_at: number; campaign: string; flow_step: string };
  debug_menu_opened: { via: DebugMenuVia };
  debug_override_changed: { kind: DebugOverrideKind; value: string };
  debug_reset: { id: string };
  debug_scenario_applied: { id: string };
  sdk_start: { sdk: string; ms: number };
  sdk_misconfigured: { sdk: string; reason: SdkMisconfiguredReason };
  media_failed: { key: string; reason: MediaFailedReason; catalog_version: number };
  app_updated: { from_version: string; to_version: string };
  link_opened: { kind: LinkOpenedKind; target?: string; campaign?: string; code?: string; route?: string; unknown_route?: boolean };
  link_paste_offered: Record<string, never>;
  link_paste_tapped: { matched: boolean };
  action_result: { action: string; result: ActionOutcome; reason?: string; ms: number };
  startup_stage: { stage: string; result: StartupStageResult; ms: number };
  entry_saved: { screen: ScreenName; words: "0" | "1_49" | "50_199" | "200_plus"; streak?: "0" | "1" | "2_9" | "10+" };
}
