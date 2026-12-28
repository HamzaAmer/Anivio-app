# باب ميا اليومي — Mia Daily Door

Approved preview: `anivio-mia-daily-preview`. Branch
`feat/mia-daily-door`, stacked on `feat/store-titles-leaderboard`.
Local only — no merge, push, build or IPA was made for this work.

## What shipped (client)

- **Placement**: small strip on Home under the greeting
  (`MiaDailyHomeStrip`) + red dot on floating Mia while today's
  door is unopened. No new tab. Floating Mia's tap still opens Mia
  chat. Routes: `miadaily`, `miaweek`, `miastreak`, `miafirst`;
  chrome (capsule bar + floating Mia) stays visible on the first
  three with the lens on Home and 168 bottom clearance, per the
  preview. `miafirst` hides chrome like onboarding.
- **Door screen**: appbar back, title «باب ميا اليومي», streak chip
  «N أيام» (server only), arched double door (two leaves, knobs,
  glowing seam, wreath badge «<weekday> — باب جديد يستنى فيك») with
  the real `MiaCharacter` behind the leaves — never an image or
  circle substitute. Greeting line is time-appropriate. Open:
  leaves `rotateY ±102°` over 1.15s (perspective `Transform`),
  buttons hide, content rises after ~750ms. Skip: protected line +
  «غيّرت رأيي — افتح الباب», still openable the same day.
  Reduced motion: door opens instantly, no rise/burst animation.
- **Content**: only from the user's own library/progress,
  deterministic by date, current (watching/reading) first, dropped
  never. Spoiler ceiling = highest watched episode / read chapter;
  Mon/Wed are opinion/memory/prediction with no wrong answer and
  no plot beyond progress. `MiaSettings.useLibrary = false` blocks
  personalization with an honest line. Empty library (or wrong
  medium, or <2 works Friday) shows Mia's honest line + explore
  CTA — no invented work or question.
- **Seven doors** (Sat→Fri, preview copy verbatim): ليلة مشاهدة
  +10 ٤٥د «ابدأ الليلة» (next two episodes), فصل على ميا +5 ١٠د
  «اقرأ الفصل», سؤال من ذاكرتك +5 «جاوب ميا» (3 hairline options,
  radio→crimson check, others dim to 42%, locks, petal burst, Mia
  reaction per option), تحدي خفيف +8 ٢٤د «اقبل التحدي», توقّع
  الجاي +5 «سجّل توقعك» (stored), اختيار ميا لك +5 «شوف اختيارها»
  (one real catalog recommendation with a why line; Arabic-subs
  are **not** claimed in the why line because the client has no
  per-work subs fact — it says «جرّب أول حلقة»), مواجهة الشخصيتين
  +5 «صوّت توّا» (sides are the user's own work titles because
  character names are not known client-side — none invented; vote
  stored, result-in-Community note in the reaction).
- **Week screen** «أسبوع الباب»: chip «كل يوم شكل», heading
  «سبعة أبواب، سبعة مزاجات / المس أي يوم وشوف شن وراه», Sat–Fri
  strip, tap previews that day, today marked.
- **Streak screen** «سلسلة الباب»: balance chip, big «X أيام»
  (sub adapts honestly when not 7), Sat–Fri sakura dots with a
  dashed-shield rest day, rows for protected rest / «فاتح
  الأبواب» at 14 (X/14) / petals in the store (+5/يوم, Sat +10,
  Tue +8), reminder toggle ON by default with a chosen time
  (08:00/09:00/12:00/20:00, default 09:00) scheduling **one**
  local notification (id 7102, replaced on every sync, permission
  requested only from the toggle), and tomorrow's dashed locked
  card with a live HH:MM:SS countdown to local midnight.
- **Completion**: reward strip «+N بتلات ساكورا — وسلسلة الباب
  ولّت X أيام. باب بكرة يفتح مع نص الليل.» + ghost «شوف سلسلتك»,
  plus a proceed button where relevant (start episode / read
  chapter / try episode 1). Action doors complete on their CTA,
  then offer the proceed step.
- **First 30 seconds** (`miafirst`): 3 steps, progress segments,
  «أقل من ٣٠ ثانية وتبدأ تتفرج», back. Step 1: Mia hero free (no
  circle), 8 genre chips, CTA disabled until ≥3 («اختار X بعد»),
  skip → step 3, saves `Prefs.favoriteGenres`. Step 2: 6 known
  works (One Piece / Attack on Titan / Demon Slayer / Jujutsu
  Kaisen / Solo Leveling / Naruto) as poster tiles — poster only
  when the real catalog carries that work, otherwise an honest
  title tile — multi-select check, «افتح أول باب», skip «ما شفت
  شيء — أنا جديد بالكامل». Step 3: petal burst, one real catalog
  recommendation matching the genres excluding known works
  (Frieren only if actually in the catalog), why line, «سلسلتك
  بدت: اليوم 1», «ابدأ الحلقة الأولى» (player) + «أضفه لمكتبتي
  وكمّل تصفح» (real `myList` planned add). Catalog unreachable →
  honest line + explore, nothing invented.
- **First-run choice**: the existing `firstrun` walkthrough is
  pre-login and install-level, so `miafirst` is **once per
  account after sign-in**, shown only when the library is empty
  (an existing library marks it seen silently). It opens only on
  the tabs, signed in — it never fights splash, `firstrun`, or
  the mandatory sign-in gate. This keeps add-to-library real.

## Server (prepared, NOT applied)

`supabase/migrations/0020_mia_daily_door.sql` — **local only, not
applied to any Supabase project**. Apply after 0019 before a test
build that carries the door.

- `mia_daily_doors` table, RLS own-row select; writes via RPCs.
- `mia_daily_state()`, `mia_daily_complete(p_choice, p_work)`,
  `mia_daily_skip()`. Weekday kind/amount computed server-side on
  the Africa/Tripoli day; the phone never sends an amount.
- Petals land in the 0019 ledger as kind `mia_door` (check
  constraint widened), deduped one per day by ref
  `mia_door:YYYY-MM-DD`. The daily-login +15 is untouched and
  separate.
- **Door streak** («سلسلة الباب») is derived server-side from
  door completions with one protected rest (skip) per
  Saturday→Friday week. It is deliberately distinct from the
  rewards login streak shown on Home, and labelled «سلسلة الباب»
  everywhere so the two never contradict.
- Choice stored (Mon answer / Wed prediction / Fri vote).
- Title «فاتح أبواب الفجر» (`title_door_opener`, added to Dart
  `rewardTitles`) unlocks in `mia_daily_complete` at 14 completed
  door days.

## Honest states & local cache

- RPCs missing/unreachable → `miaDailyState` stays null: no streak
  chip, no invented numbers, streak screen says so plainly,
  completion failure keeps the locked choice and offers retry.
  The door content itself still opens (it is library-derived).
- Per-account local cache (`AccountScope.key`, never unscoped)
  drives the Home strip and red dot before/without the server;
  reloaded on `userTick`/account switch, cleared on sign-out.
  Reminder pref/time and the first-30s seen flag are per-account
  too. A door completed on another device shows correctly once
  `mia_daily_state` loads.

## Known gaps

- Titles screen progress for «فاتح أبواب الفجر» reads `stats.door_days`,
  which `rewards_state` (0019) does not return yet — it shows 0/14
  until unlocked (then full). The streak screen shows the real
  X/14 from `mia_daily_state`. Fix by adding `door_days` to
  `rewards_state` when 0020 is applied.
- Thursday why-line never claims Arabic subtitles (no client fact).
- Friday sides are work titles, not character names (unknown).
- Reminder fires once per schedule; it re-syncs on app open /
  door completion / toggle, so a phone left closed for days gets
  one reminder, not a daily series.
- Community display of Friday results is not built; the vote is
  stored server-side for it.

## Device checklist (Hamza's iPhone, after SQL apply + approved build)

1. Home: strip under greeting shows today's door; red dot on
   floating Mia; tap Mia still opens Mia chat.
2. Open door: leaves swing, Mia behind them, content rises;
   light mode readable; reduced motion opens instantly.
3. Each weekday door matches its type; Mon answer locks/dims,
   reaction shows, petals + streak in the reward strip match the
   store balance.
4. Skip → protected line → reopen same day → complete.
5. Week screen: today marked, tap previews other days.
6. Streak screen: dots/rest shield, X/14, reminder toggle + time
   (notification actually arrives), countdown ticks to midnight.
7. New account: first-30s appears once after sign-in; genre gate,
   known works, recommendation, add-to-library really adds.
8. Sign out/in as another account: no previous door status, dot,
   or first-30s leakage.
9. Before SQL is applied: door opens, completion fails honestly,
   no fake petals/streak anywhere.
