# Safari Dark Mode

The appearance of websites viewed in Safari, including darkening, themes, and user preferences that apply to particular parts of a website.

## Language

### Appearance

**Darkening**:
The change from a webpage's original appearance to a dark color scheme supplied by the extension.
_Avoid_: Inversion (a particular way of changing colors, not the overall behavior)

**Theme**:
A collection of appearance choices for darkened webpages.
_Avoid_: Mode (which can also refer to when darkening activates)

**Adaptive appearance**:
A dark appearance that aims to preserve the website's recognizable accent colors.
_Avoid_: Inversion

**Palette theme**:
A theme with a user-selected background, text, and link palette.
_Avoid_: Adaptive appearance (when a chosen palette is intended)

**Built-in theme**:
A supplied, immutable theme that a user may select or use as the starting point for a custom theme.
_Avoid_: Editable preset

**Custom theme**:
A reusable theme owned and editable by the user.
_Avoid_: Site rule (a scoped override rather than a reusable theme)

**Appearance preview**:
An unsaved evaluation of draft edits and override removals at the selected scope against the latest saved configuration. Ordinary inheritance and narrower overrides still apply. On a real page, explicit preview can temporarily bypass ordinary activation and native-dark preservation when Safari grants access, purchase access is valid, and Pause Everywhere is off. Discarding the preview reveals the current saved behavior.
_Avoid_: Saved site rule

**Appearance override**:
An explicitly saved appearance value that replaces the corresponding value inherited from the selected theme or broader scope without changing the reusable theme.
_Avoid_: Edited theme (which changes the reusable theme itself)

**Rendering method**:
The way the extension transforms a webpage to produce the effective appearance. It is independent of the selected theme.
_Avoid_: Adaptive appearance (a visual goal rather than a rendering algorithm)

**Native dark mode**:
A dark appearance supplied by the website itself. Each authorized frame inherits the top-level website's settings and is evaluated for its own native dark mode, including when its appearance changes.
_Avoid_: System dark mode

**System appearance**:
The device's light or dark appearance setting.
_Avoid_: Native dark mode (which refers to the website)

**Compatibility fix**:
A correction for a website-specific rendering issue supplied by the product, rather than an appearance preference created by a user.
_Avoid_: Site rule

### Activation

**Default activation mode**:
The user's baseline choice of Always On, Always Off, Follow System, or Schedule for webpages without an applicable activation override.
_Avoid_: Master switch

**Site activation override**:
A site rule's explicit Always On, Always Off, or Follow System choice, replacing the inherited activation value. Use Default removes the override; a website may inherit Schedule but does not have its own schedule in v1.
_Avoid_: Default activation mode

**Schedule**:
A device-local activation mode that enables darkening during a selected time window on selected weekdays, using the device's current local time.
_Avoid_: System appearance (which follows the device's light or dark setting)

**Pause Everywhere**:
A device-local suspension of darkening across websites that persists until explicitly resumed, including across app and browser restarts, while preserving saved preferences and site rules.
_Avoid_: Always Off (a default activation mode that site rules can override)

**Temporary tab override**:
A change to darkening in the current tab that does not modify saved preferences and lasts until the tab leaves its current hostname, closes, or the user restores its saved behavior.
_Avoid_: Site activation override (a persistent preference)

### Website preferences

**Site rule**:
A user's saved preference overrides for webpages within a particular website scope.
_Avoid_: Exception (a rule can customize appearance as well as disable darkening)

**Rule scope**:
The part of a website covered by a site rule: an entire domain, exact hostname, website section, or exact page path.
_Avoid_: Site (when the distinction between an entire domain and part of it matters)

**Domain scope**:
A rule scope covering a registrable domain and its subdomains, with public and private suffix boundaries respected.
_Avoid_: Exact hostname

**Hostname scope**:
A rule scope covering only one exact hostname.
_Avoid_: Entire domain

**Section scope**:
A rule scope covering a path and its descendant paths on a particular hostname.
_Avoid_: Text prefix (a similar-looking sibling path is not necessarily part of the same section)

**Page-path scope**:
A rule scope covering one exact path on a particular hostname, independent of query parameters and URL fragments.
_Avoid_: Full-URL scope

**Global appearance defaults**:
The user's baseline theme and appearance preferences for websites, subject to applicable site-rule overrides.
_Avoid_: All website rules

**Inherited value**:
A preference supplied by a broader applicable site rule or the user's defaults until a more specific rule explicitly overrides it.
_Avoid_: Copied setting (an inherited value remains connected to its source)

**Preference sync**:
Optional sharing of the user's theme collection, persistent site rules, and global appearance defaults between their devices.
_Avoid_: Browsing-history sync

**Preference conflict**:
Competing edits to the same saved preference across devices. Conflicts resolve automatically and deterministically to one convergent value; independent preference edits are retained. Exact chronological edit-order provenance across offline devices is not guaranteed.
_Avoid_: User-managed merge; strict chronological last-edit-wins guarantee

**Cloud configuration**:
The user's synchronized theme collection, persistent site rules, and global appearance defaults. Deleting it ends participation in that configuration without deleting device-local preferences.
_Avoid_: Local configuration

### Support

**Appearance problem report**:
An explicitly authorized, user-reviewed report describing a rendering problem on a website, with relevant non-sensitive diagnostics and optional user-provided attachments.
_Avoid_: Automatic telemetry

### Product access

**Subscription trial**:
An introductory period of full access that starts an automatically renewing subscription, with payment deferred until the trial ends unless the subscription is canceled.
_Avoid_: No-commitment trial (which does not start a subscription)

**Individual subscription**:
Recurring access for the purchaser across their supported devices.
_Avoid_: Single-device purchase

**Family subscription**:
Recurring access that the purchaser can share with eligible family members through Apple's Family Sharing.
_Avoid_: Shared settings (purchase access does not merge the family's preferences)

**Permanent unlock**:
A one-time purchase granting non-expiring access, including future versions and features released within this app.
_Avoid_: Subscription; perpetual maintenance promise

## Rendering engine direction

The corrected Dark Reader adaptation is the conditional reference for the first dynamic rendering implementation. [Issue #4](https://github.com/danielbyon/safari-dark-mode-extension/issues/4) preserves the frozen study and transfers its unfinished tests and product requirements. The product still needs implementation and qualification on supported Safari platforms. Dark Reader and Noir comparisons are optional. [Research archive](https://github.com/danielbyon/safari-dark-mode-extension/tree/d009dae53628ba4ac9f013f9f1d56177e0d49929/Probes/WebsiteRenderer) · [ADR 0010](docs/adr/0010-conditional-dark-reader-rendering-baseline.md) · [Feasibility findings and receiving issues](docs/evidence/rendering-feasibility/final-feasibility-summary.md)
