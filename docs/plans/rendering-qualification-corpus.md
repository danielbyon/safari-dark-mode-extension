# Rendering qualification corpus v1

**Status:** The owner-approved 50-site corpus v1, en-US/United States locale, logged-out workflows, and versioned equivalent-coverage replacement rules are frozen under protocol v1.0 at checkpoint F (2026-12-05). The roster does not mean that every site is currently accessible or qualified. Reserves add category coverage but do not replace or erase a case result.

## 1. Approved corpus and run conditions

Use the owner-approved public-site locale en-US and region United States. Record America/Los_Angeles when local time can affect a page or scheduled behavior.

Run logged out, without personal browsing data and without creating or changing accounts. Keep the locale, region, device, and browser build fixed within each pair. Record the final URL, date, page title or visible landmark, consent state, site theme, settings, viewport, zoom, and cache/network condition. Do not bypass access controls, paywalls, consent choices, or regional restrictions.

The sites are live and may change. For a changing feed or data view, record the exact item, timestamp, route, and visible state in both arms. If a page is blocked, requires sign-in, changes materially, or cannot be returned to the recorded state, preserve the original case as NOT_RUN or record the deviation. Use only a predeclared reserve for an access or availability limitation, and retain the original disposition.

Anonymous public-page spot checks support case selection only; they are not Safari-extension qualification. The browser and OS build were not recorded. On 2026-12-05, the pinned Wikipedia Pizza revision and MDN input reference visibly changed to their site-owned Dark appearances after selecting Dark through each page's own control, without signing in. DuckDuckGo's listed dark-theme URL rendered a dark search interface and controls, but the result list was not visibly populated in the capture. These observations come from rendered pages, not theme-setting documentation. The visual checks were not retained as screenshot artifacts. Repeat them in the pinned qualification environment before relying on them.

The same anonymous checks found public Amazon product results and Bing search results. Google Search returned 429, eBay returned 403, Walmart showed a robot challenge, and Reddit showed a CAPTCHA. Do not bypass these controls. If a block persists at preflight, preserve the original case as NOT_RUN and use only its listed reserve for supplemental coverage. A public check of W3Schools S39 visibly showed the example with its embedded YouTube thumbnail and player controls on 2026-12-05; playback was left stopped. This confirms a public embed for browsing context only, not Safari frame eligibility, permission, transport, or extension behavior.

An anonymous public fetch on 2026-12-05 opened Target's coffee results and Hacker News' front page. The current fetch could not verify Etsy's search page; treat Etsy as a reserve candidate and check it at preflight. These observations are availability checks only, not Safari qualification or evidence that a page will remain accessible.

## 2. Candidate sites

Tags name the behavior to inspect; they do not claim that the page passed or even exposed that behavior. Check URL availability, consent requirements, and the exact interaction during the later qualification work. Use the same page state for extension-off and candidate observations.

| ID | Site and candidate page | Proposed path through the page | Coverage tags |
|---|---|---|---|
| S01 | [Wikipedia — Pizza, pinned revision](https://en.wikipedia.org/w/index.php?title=Pizza&oldid=1387307227) | Read the lead, open one identified illustration, follow a section anchor, return, and compare the site-owned Light and Dark appearance settings while logged out. | Everyday article, navigation, image; Dark appearance visibly confirmed anonymously on 2026-12-05 |
| S02 | [Encyclopaedia Britannica — Color vision](https://www.britannica.com/science/color-vision) | Read the introduction, follow an in-page heading, and inspect the article image and links without signing in. | Article, image, access-wall risk |
| S03 | [The Guardian — World](https://www.theguardian.com/world) | Record one visible lead story, open it, follow an in-article link, and return to the same recorded URL. | Editorial, dynamic feed, navigation |
| S04 | [NPR — News](https://www.npr.org/sections/news/) | Open a recorded story, inspect its text and any embedded media, then return to the section. | Editorial, media, dynamic feed |
| S05 | [CBC — News](https://www.cbc.ca/news) | Open a recorded story, scroll through the article, and inspect its page controls and embedded media. | Editorial, dynamic feed, media |
| S06 | [MDN — HTML input element](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/input) | Compare the site-owned Light and Dark appearance settings, navigate to the input-types table, and keyboard-focus a control or link. | Documentation, forms, controls, focus; Dark appearance visibly confirmed anonymously on 2026-12-05 |
| S07 | [W3C WAI — Forms tutorials](https://www.w3.org/WAI/tutorials/forms/) | Open a form tutorial, follow its example links, and inspect labels, instructions, and controls. | Documentation, forms, accessibility |
| S08 | [Python documentation — Data structures](https://docs.python.org/3/tutorial/datastructures.html) | Use the table of contents, inspect a code block, and follow a section link. | Documentation, code, navigation |
| S09 | [The Rust Programming Language — Ownership](https://doc.rust-lang.org/book/ch04-00-understanding-ownership.html) | Follow a section anchor and inspect syntax-highlighted examples and in-page navigation. | Documentation, code, controls |
| S10 | [React — Learn](https://react.dev/learn) | Navigate between tutorial sections and exercise a public interactive example if it loads without sign-in. | Documentation, dynamic application, controls |
| S11 | [Apple — Compare iPhone](https://www.apple.com/iphone/compare/) | Compare visible product rows, use a comparison control if offered, and follow a product link. | Commerce, tables, controls, media |
| S12 | [IKEA — Desks](https://www.ikea.com/us/en/cat/desks-computer-desks-20649/) | Apply one visible category filter, open a product card, and return to the same listing. | Commerce, filters, images, dynamic content |
| S13 | [Amazon — USB-C charger search](https://www.amazon.com/s?k=usb+c+charger) | Record one public result, open its product page, and inspect images, options, and details. Do not add to cart, enter a postal code, or sign in. | Mainstream commerce, search, product details, anonymous results observed |
| S14 | [Etsy — Ceramic mug search](https://www.etsy.com/search?q=ceramic%20mug) | Record a result, open its listing, inspect product images and option controls, then return. | Commerce, dynamic results, controls, images |
| S15 | [eBay — Ceramic mug search](https://www.ebay.com/sch/i.html?_nkw=ceramic+mug) | Apply one listing filter, open a result, and return to the recorded search state. If access is denied, leave it NOT_RUN; do not bypass the response. | Commerce, forms, controls, dynamic results, anonymous-access risk observed |
| S16 | [OpenStreetMap — Central London](https://www.openstreetmap.org/#map=15/51.5074/-0.1278) | Record map center, zoom, and layer; zoom once, open and dismiss the layer selector, then restore the starting view. | Map, dynamic controls, tiles |
| S17 | [Google Maps — Central London](https://www.google.com/maps/@51.5074,-0.1278,15z) | Record the visible map state, zoom once, use a map control, and return to the recorded center and zoom. | Map, dynamic application, controls |
| S18 | [Google Search — coffee](https://www.google.com/search?q=coffee) | Record the query and visible result landmarks if the public page loads; do not dismiss or bypass an access challenge. | Mainstream search, dynamic results, anonymous-access risk observed |
| S19 | [Bing Search — weather today](https://www.bing.com/search?q=weather+today) | Record the query and visible result landmarks; open one result and return to the same results page. | Mainstream search, dynamic results, anonymous results observed |
| S20 | [DuckDuckGo — privacy, dark theme](https://duckduckgo.com/?q=privacy&kae=d) | Record the query and rendered theme, inspect public results if present, and return to the same page. | Native-dark interface observation only; the result list was not visibly populated, so search-content behavior is NOT_RUN. Protocol v1.0 does not count S20 as active-search supplemental coverage. |
| S21 | [YouTube — public video](https://www.youtube.com/watch?v=dQw4w9WgXcQ) | Inspect the player and media, play and pause, and record whether a site-owned dark theme is available without signing in. | Video, controls, preserved media, native-theme candidate |
| S22 | [Vimeo — Staff picks](https://vimeo.com/channels/staffpicks) | Open a recorded public video, inspect its player, play/pause if available, and return to the channel. | Video, controls, preserved media, dynamic feed |
| S23 | [Wikimedia Commons — Wikimedia logo SVG](https://commons.wikimedia.org/wiki/File:Wikimedia-logo.svg) | Open the file page, inspect the rendered vector and metadata, and follow one image-page control. | SVG, image, controls |
| S24 | [Unsplash — Landscape search](https://unsplash.com/s/photos/landscape) | Open a recorded photograph, inspect the image and caption/details, then return to the same results page. | Photography, content images, dynamic results |
| S25 | [Spotify — Today's Top Hits](https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M) | Inspect the playlist and player controls; play a preview only if it is publicly available without sign-in. | Audio, controls, dynamic media, access-wall risk |
| S26 | [Our World in Data — Life expectancy chart](https://ourworldindata.org/grapher/life-expectancy) | Record the selected series and year, change one chart control, and restore the starting selection. | Chart, SVG/canvas candidate, controls |
| S27 | [Walmart — Coffee search](https://www.walmart.com/search?q=coffee) | Record one public result, open its product page, and inspect images, options, and details without signing in or starting checkout. If a robot challenge persists, leave it NOT_RUN; do not solve it. | Mainstream commerce, search, product details, anonymous-access risk observed |
| S28 | [Target — Coffee search](https://www.target.com/s?searchTerm=coffee) | Record one public result, open its product page, and inspect images, options, and details without signing in or starting checkout. | Mainstream commerce, search, product details |
| S29 | [AccuWeather — San Francisco forecast](https://www.accuweather.com/en/us/san-francisco/94103/weather-forecast/347629) | Record the visible forecast and local timestamp, inspect one forecast view, and return to the same location. | Everyday browsing, weather, time-sensitive content |
| S30 | [Allrecipes — Pancake search](https://www.allrecipes.com/search?q=pancakes) | Record one recipe result, open it, inspect ingredients and steps, and return to the same search. | Everyday browsing, recipes, images, navigation |
| S31 | [Stack Overflow — Sorted-array question](https://stackoverflow.com/questions/11227809/why-is-processing-a-sorted-array-faster-than-an-unsorted-array) | Read the question, inspect code and votes, keyboard-focus a control, and follow one answer link or anchor. | Forum, code, controls, focus |
| S32 | [Yelp — Restaurants](https://www.yelp.com/search?find_desc=restaurants&find_loc=San+Francisco%2C+CA) | Record the public listing state, open one result, inspect its photos and details, then return without signing in or contacting a business. | Everyday browsing, local listings, photos, dynamic results |
| S33 | [Hacker News](https://news.ycombinator.com/) | Record one visible story, open it, return, and inspect the discussion link and text layout. | Forum, dynamic list, navigation |
| S34 | [Reddit — AskScience](https://www.reddit.com/r/askscience/) | Record one visible post, open it, inspect comments and page controls, and return without signing in. If a CAPTCHA appears, leave it NOT_RUN; do not solve it. | Social, forum, dynamic content, anonymous-access risk observed |
| S35 | [Discourse Meta — Community](https://meta.discourse.org/c/community/5) | Open a recorded topic, inspect replies and controls, then return to the category listing. | Forum, dynamic content, controls |
| S36 | [GOV.UK — Income Tax](https://www.gov.uk/income-tax) | Follow one guide link and inspect its navigation, headings, links, and service call-to-action. | Public service, article, navigation |
| S37 | [Zillow — Homes for sale](https://www.zillow.com/homes/for_sale/) | Record the public listing state, inspect one property card and its details, and return without signing in or entering a location. | Everyday browsing, listings, maps, photos, dynamic results |
| S38 | [Airbnb — Stays](https://www.airbnb.com/) | Browse public stay listings, inspect one result and its photos, and return without signing in or booking. | Everyday browsing, travel listings, photos, dynamic results |
| S39 | [W3Schools example page with embedded YouTube player](https://www.w3schools.com/html/tryit.asp?filename=tryhtml_youtubeiframe) | Inspect the public top-level example and the embedded player's visible appearance and controls. Do not interact with the cross-origin child, play, sign in, save, or publish. | The top-level W3Schools document is eligible for active transformation; its cross-origin YouTube child frame is ungranted and must remain untouched. Public embedded-content case; F04 retains deterministic boundary coverage. |
| S40 | [W3Schools — HTML forms](https://www.w3schools.com/html/html_forms.asp) | Inspect the example and form fields; use a public runnable example only if it loads without sign-in. | Documentation, forms, controls |
| S41 | [DeepL Translator](https://www.deepl.com/translator) | Inspect source/target language controls and an empty or non-sensitive sample input; do not submit personal text. | Web application, forms, controls |
| S42 | [WolframAlpha — Integral example](https://www.wolframalpha.com/input?i=integral+x%5E2) | Inspect the query and result layout, then focus the query control without changing account state. | Web application, math rendering, controls |
| S43 | [Excalidraw](https://excalidraw.com/) | Create a disposable local drawing, use one toolbar control, and discard it before leaving. | Canvas, SVG/canvas, controls, dynamic application |
| S44 | [CodePen](https://codepen.io/) | Inspect a public pen preview if available without sign-in; use only a disposable page and do not save or publish. | Web application, code, preview, dynamic content |
| S45 | [Observable — D3 bar chart](https://observablehq.com/@d3/bar-chart/2) | Inspect the rendered chart, exercise a public view control if present, and return to the notebook. | Chart, SVG, notebook, dynamic content |
| S46 | [Khan Academy — Algebra](https://www.khanacademy.org/math/algebra) | Open a lesson, inspect its explanation and controls, and exercise only a public preview without signing in. | Education, forms/controls, video candidate |
| S47 | [Smithsonian National Museum of Natural History — Exhibits](https://naturalhistory.si.edu/exhibits) | Open an exhibit page, inspect its images and navigation, and return to the exhibit list. | Museum, image, long-form content |
| S48 | [MedlinePlus — Health topics](https://medlineplus.gov/healthtopics.html) | Open a recorded topic, inspect its headings and related links, and return to the topic list. | Health information, long-form content, navigation |
| S49 | [Internet Archive — Prelinger collection](https://archive.org/details/prelinger) | Open a recorded public item, inspect media and metadata controls, and play only if freely available. | Media, video, controls, access-wall risk |
| S50 | [Open Library — Sherlock Holmes search](https://openlibrary.org/search?q=Sherlock%20Holmes) | Record a result, open its book page, inspect cover and metadata, and return to the same search. | Library catalog, forms, images, dynamic results |

## 3. Approved coverage profile and reserves

The owner-approved 50-site roster retains two map cases, one scientific-data chart, and one government information page. It reduces duplication in those groups in favor of mainstream search, commerce, and everyday browsing, including Amazon. This describes the intended coverage mix; it does not claim population representativeness or current availability on every build.

| Candidate group | Cases |
|---|---|
| Search | S18–S20 |
| Commerce | S11–S15, S27–S28 |
| Maps | S16–S17 |
| Government information | S36 |
| Scientific-data chart | S26 |
| Everyday browsing | S29–S30, S32, S37–S38 |
| Site-owned native-dark behavior observed | S01, S06, S20 |
| Public embedded content observed | S39 |

The public corpus samples common page types and interactions. Deterministic fixtures provide controlled states that live sites cannot hold stable.

### Access-restricted case reserves

Use these predeclared, within-roster reserve mappings only when the original page is blocked or unavailable before measurement. Keep the original case and its NOT_RUN disposition. Run the reserve under its own corpus ID and report it as supplemental category coverage; it does not turn the original into a pass or remove a recorded failure.

| Original case | Reserve already in corpus v1 | Coverage retained and limitation |
|---|---|---|
| S18 Google Search | S19 Bing Search | Mainstream public search. S19 may add supplemental active-search coverage under its own ID; it never replaces S18 or clears its NOT_RUN disposition. S20 is excluded from search reserves because it is assigned to native-dark preservation and its observed result list was blank. |
| S15 eBay | S14 Etsy | Public marketplace listings and controls. Etsy access was not verified by the current anonymous fetch; check it at preflight. If both pages are blocked, preserve the marketplace gap as NOT_RUN. |
| S27 Walmart | S28 Target | Mainstream retailer search and product details. An anonymous fetch displayed filters and product listings on Target's coffee results page on 2026-12-05. This is supplemental coverage under S28's ID, not Walmart qualification. |
| S34 Reddit | S33 Hacker News | Public discussion feed and thread navigation. An anonymous fetch displayed the Hacker News front page on 2026-12-05. It does not cover Reddit-specific social or personalization behavior and cannot replace S34. |

Do not select a reserve because its performance result is better. If the reserve is also blocked, or does not preserve the required behavior, record the coverage gap and ask the owner before adding a site or changing corpus v1.

The corpus samples common page types and interactions. Deterministic fixtures provide controlled states that live sites cannot hold stable.

| Fixture | Proposed family |
|---|---|
| F01 | Fixed content, forms, product controls, media, and semantic states. |
| F02 | Repeatable DOM and CSS mutations, stylesheet replacement, shadow roots, and route changes. |
| F03 | Known site-owned light and dark transitions, including repeated detection. |
| F04 | Same- and cross-origin frames, resource grants and revocation, redirects, nested imports, and fail-closed reads. |
| F05 | Preference inheritance, site overrides, preview eligibility, Use My Theme, and discard or recovery. |
| F06 | Product-controlled roles, states, focus, contrast, and accessible recovery. |

These fixture-family names describe required coverage. They do not claim that fixtures have been implemented or run.

| Requirement family | Candidate coverage | Fixture family |
|---|---|---|
| Content and documentation | S01–S10, S36, S40, S47–S50 | F01 |
| Commerce and product controls | S11–S15, S27–S28 | F01 |
| Search workflows | S18–S20 | F01, F02 |
| Everyday browsing | S29–S30, S32, S37–S38 | F01, F02 |
| Forums and social pages | S31–S35 | F02 |
| Dynamic applications and maps | S10, S16–S17, S29–S30, S32, S37–S38, S41–S45 | F02 |
| Native-dark behavior | S01, S06, and S20 were observed rendering in their own dark modes anonymously; S21 remains unverified | F03 |
| Forms, controls, focus, and recovery | S06–S07, S11–S15, S27–S30, S36, S40–S42, S46 | F01, F06 |
| SVG, charts, and canvas | S23, S26, S43, S45 | F01 |
| Images, video, and audio | S01–S05, S11–S15, S21–S25, S30, S32, S37–S39, S47–S50 | F01 |
| Public embedded content | S39 measures the granted W3Schools top-level page; observe the ungranted YouTube child frame without extension writes or transformation. | F04 |
| Authorized frames and resource access | A public embed provides browsing context only; it does not replace controlled permission boundaries | F04 |
| Scoped customization and preview | Public sites provide usability context, not a stable preference oracle | F05 |
| WCAG 2.2 AA in product-controlled output | Public pages help attribute regressions; they are not conformance tests | F06 |

The existing [Issue #4 comparison protocol](rendering-comparison-protocol.md) and its evidence provide the starting point. Any changed family or added requirement needs a recorded reason and owner review.

## 4. Corpus handling rules

1. Keep the approved en-US/United States locale and the same device region throughout each paired run. Record America/Los_Angeles when behavior depends on local time.
2. Pair extension-off and candidate observations on the same exact URL, visible state, consent choice, and content landmark. Do not compare different headlines, map layers, chart ranges, or product selections.
3. Preserve an extension-off reference so existing site behavior can be separated from candidate-associated changes.
4. Record a page revision when available. For live content, record its title, publication or data timestamp, exact route, and visible landmark before collecting measurements.
5. Keep public-site compatibility observations separate from deterministic controls. A live page is not a substitute for a fixture state it cannot reproduce.
6. Do not enter credentials, purchase data, personal content, or account settings. If a required interaction is behind sign-in or a paywall, record the limitation and leave the case NOT_RUN.
7. Corpus v1 and the equivalent-coverage versioning process are owner-approved. Record the corpus version, page IDs, exact routes, locale/region, coverage tags, and reserve mapping with each run.
8. A one-for-one replacement with equivalent coverage increments the minor version. A change to coverage, weights, or acceptance scope increments the major version. Obtain owner approval of the reason, old-to-new mapping, and new version before exercising a replacement.
9. Preserve every version and every case result, including FAIL, INCONCLUSIVE, and NOT_RUN with its reason. A newly unavailable site remains in its original version with its recorded disposition. A later version may add a replacement for a documented access or availability reason, never to improve a result.
10. Never replace a correctness or performance failure with a reserve. Keep the original failure until the defect is corrected and the applicable failed condition is requalified; a corpus-version change cannot convert it to PASS.
11. Finite-workload qualification uses its named cases and requires no statistical corpus weights. Use weights only for a separately justified population study, with the target population and weights approved before sampling.
