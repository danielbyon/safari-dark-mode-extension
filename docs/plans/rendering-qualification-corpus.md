# Rendering qualification corpus proposal

**Status:** A–B proposal for owner review. The approved corpus size is 50 sites. These entries are candidates, not a frozen corpus; no candidate has been scored.

## 1. Proposed locale and run conditions

Propose one public-site locale and region for comparable captures: locale en-US, region United States, with America/Los_Angeles recorded as the local time zone when a page or schedule depends on time. This is a proposal for checkpoint F, not an accepted owner decision.

Run logged out, without personal browsing data, and without creating or changing accounts. Keep the same browser/device region and locale for paired observations. Record the exact final URL, date, page title or visible landmark, consent state, site theme, settings, viewport, zoom, and cache/network condition. Do not bypass an access control, paywall, consent choice, or regional restriction.

The entries below are live public pages, so they can change between runs. For a changing feed or data view, record the exact item, timestamp, route, and visible state used for the paired comparison. If a page is unavailable, requires sign-in, changes materially, or cannot be returned to the same state, mark that case NOT_RUN or record a deviation. Do not replace a case after seeing a result. Any replacement belongs in the corpus review before checkpoint F freezes the set.

## 2. Candidate sites

Tags name the behavior to inspect; they do not claim that the page passed or even exposed that behavior. Check URL availability, consent requirements, and the exact interaction during the later qualification work. Use the same page state for extension-off and candidate observations.

| ID | Site and candidate page | Proposed path through the page | Coverage tags |
|---|---|---|---|
| S01 | [Wikipedia — Color vision](https://en.wikipedia.org/wiki/Color_vision) | Read the lead, open one identified illustration, follow a section anchor, return, and record any site-owned appearance control available while logged out. | Article, navigation, image, native-theme candidate |
| S02 | [Encyclopaedia Britannica — Color vision](https://www.britannica.com/science/color-vision) | Read the introduction, follow an in-page heading, and inspect the article image and links without signing in. | Article, image, access-wall risk |
| S03 | [The Guardian — World](https://www.theguardian.com/world) | Record one visible lead story, open it, follow an in-article link, and return to the same recorded URL. | Editorial, dynamic feed, navigation |
| S04 | [NPR — News](https://www.npr.org/sections/news/) | Open a recorded story, inspect its text and any embedded media, then return to the section. | Editorial, media, dynamic feed |
| S05 | [CBC — News](https://www.cbc.ca/news) | Open a recorded story, scroll through the article, and inspect its page controls and embedded media. | Editorial, dynamic feed, media |
| S06 | [MDN — HTML input element](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/input) | Navigate to the input-types table and keyboard-focus a documented control or link. | Documentation, forms, controls, focus |
| S07 | [W3C WAI — Forms tutorials](https://www.w3.org/WAI/tutorials/forms/) | Open a form tutorial, follow its example links, and inspect labels, instructions, and controls. | Documentation, forms, accessibility |
| S08 | [Python documentation — Data structures](https://docs.python.org/3/tutorial/datastructures.html) | Use the table of contents, inspect a code block, and follow a section link. | Documentation, code, navigation |
| S09 | [The Rust Programming Language — Ownership](https://doc.rust-lang.org/book/ch04-00-understanding-ownership.html) | Follow a section anchor and inspect syntax-highlighted examples and in-page navigation. | Documentation, code, controls |
| S10 | [React — Learn](https://react.dev/learn) | Navigate between tutorial sections and exercise a public interactive example if it loads without sign-in. | Documentation, dynamic application, controls |
| S11 | [Apple — Compare iPhone](https://www.apple.com/iphone/compare/) | Compare visible product rows, use a comparison control if offered, and follow a product link. | Commerce, tables, controls, media |
| S12 | [IKEA — Desks](https://www.ikea.com/us/en/cat/desks-computer-desks-20649/) | Apply one visible category filter, open a product card, and return to the same listing. | Commerce, filters, images, dynamic content |
| S13 | [REI — Men's jackets](https://www.rei.com/c/mens-jackets) | Sort or filter the listing, open one product, and inspect size/color controls if available without sign-in. | Commerce, forms, controls, images |
| S14 | [Etsy — Ceramic mug search](https://www.etsy.com/search?q=ceramic%20mug) | Record a result, open its listing, inspect product images and option controls, then return. | Commerce, dynamic results, controls, images |
| S15 | [eBay — Ceramic mug search](https://www.ebay.com/sch/i.html?_nkw=ceramic+mug) | Apply one listing filter, open a result, and return to the recorded search state. | Commerce, forms, controls, dynamic results |
| S16 | [OpenStreetMap — Central London](https://www.openstreetmap.org/#map=15/51.5074/-0.1278) | Record map center, zoom, and layer; zoom once, open and dismiss the layer selector, then restore the starting view. | Map, dynamic controls, tiles |
| S17 | [Google Maps — Central London](https://www.google.com/maps/@51.5074,-0.1278,15z) | Record the visible map state, zoom once, use a map control, and return to the recorded center and zoom. | Map, dynamic application, controls |
| S18 | [MapLibre GL JS — Examples](https://maplibre.org/maplibre-gl-js/docs/examples/) | Open a recorded map example, use a map control, and return to the examples list. | Documentation, map, WebGL candidate |
| S19 | [NASA Worldview](https://worldview.earthdata.nasa.gov/) | Record the selected date and layers, toggle one layer, and restore the initial view. | Map, imagery, controls, dynamic application |
| S20 | [USGS — Earthquake map](https://earthquake.usgs.gov/earthquakes/map/) | Record the displayed time range, select one event or filter, and restore the initial map state. | Map, charts, controls, dynamic data |
| S21 | [YouTube — public video](https://www.youtube.com/watch?v=dQw4w9WgXcQ) | Inspect the player and media, play and pause, and record whether a site-owned dark theme is available without signing in. | Video, controls, preserved media, native-theme candidate |
| S22 | [Vimeo — Staff picks](https://vimeo.com/channels/staffpicks) | Open a recorded public video, inspect its player, play/pause if available, and return to the channel. | Video, controls, preserved media, dynamic feed |
| S23 | [Wikimedia Commons — Wikimedia logo SVG](https://commons.wikimedia.org/wiki/File:Wikimedia-logo.svg) | Open the file page, inspect the rendered vector and metadata, and follow one image-page control. | SVG, image, controls |
| S24 | [Unsplash — Landscape search](https://unsplash.com/s/photos/landscape) | Open a recorded photograph, inspect the image and caption/details, then return to the same results page. | Photography, content images, dynamic results |
| S25 | [Spotify — Today's Top Hits](https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M) | Inspect the playlist and player controls; play a preview only if it is publicly available without sign-in. | Audio, controls, dynamic media, access-wall risk |
| S26 | [Our World in Data — Life expectancy chart](https://ourworldindata.org/grapher/life-expectancy) | Record the selected series and year, change one chart control, and restore the starting selection. | Chart, SVG/canvas candidate, controls |
| S27 | [FRED — Gross Domestic Product](https://fred.stlouisfed.org/series/GDP) | Inspect the chart and series metadata, change the displayed range if available, and restore it. | Chart, dynamic data, controls |
| S28 | [World Bank — GDP indicator](https://data.worldbank.org/indicator/NY.GDP.MKTP.CD) | Inspect the chart and country selector, choose one country, and return to the recorded view. | Chart, forms, data visualization |
| S29 | [NOAA — Climate at a Glance](https://www.ncei.noaa.gov/access/monitoring/climate-at-a-glance/) | Select a recorded region or period, inspect the resulting visualization, and restore the initial selection. | Chart, forms, dynamic data |
| S30 | [Data.gov — Climate datasets](https://catalog.data.gov/dataset?tags=climate) | Inspect one recorded result, apply a filter or sort, and open its metadata page. | Data table, forms, dynamic results |
| S31 | [Stack Overflow — Sorted-array question](https://stackoverflow.com/questions/11227809/why-is-processing-a-sorted-array-faster-than-an-unsorted-array) | Read the question, inspect code and votes, keyboard-focus a control, and follow one answer link or anchor. | Forum, code, controls, focus |
| S32 | [GitHub Docs — Theme settings](https://docs.github.com/en/get-started/accessibility/managing-your-theme-settings) | Read the theme guidance and inspect the public page. Do not sign in or change account settings; test an actual site-owned theme only if available without an account. | Documentation, native-theme candidate, controls |
| S33 | [Hacker News](https://news.ycombinator.com/) | Record one visible story, open it, return, and inspect the discussion link and text layout. | Forum, dynamic list, navigation |
| S34 | [Reddit — AskScience](https://www.reddit.com/r/askscience/) | Record one visible post, open it, inspect comments and page controls, and return without signing in. | Social, forum, dynamic content |
| S35 | [Discourse Meta — Community](https://meta.discourse.org/c/community/5) | Open a recorded topic, inspect replies and controls, then return to the category listing. | Forum, dynamic content, controls |
| S36 | [GOV.UK — Income Tax](https://www.gov.uk/income-tax) | Follow one guide link and inspect its navigation, headings, links, and service call-to-action. | Public service, article, navigation |
| S37 | [IRS — Topic 551](https://www.irs.gov/taxtopics/tc551) | Read the topic, use an in-page or related-topic link, and inspect notice/callout styling. | Public service, long-form text, links |
| S38 | [California DMV — Driver licenses](https://www.dmv.ca.gov/portal/driver-licenses-identification-cards/) | Follow one informational step and inspect any public form or service controls without starting an account flow. | Public service, forms, controls |
| S39 | [U.S. Web Design System — Form component](https://designsystem.digital.gov/components/form/) | Inspect the live example, labels, help/error states, and keyboard focus. | Forms, controls, validation, accessibility |
| S40 | [W3Schools — HTML forms](https://www.w3schools.com/html/html_forms.asp) | Inspect the example and form fields; use an embedded runnable example only if it is available without sign-in. | Documentation, forms, controls |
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

## 3. Coverage summary

The public corpus samples common page types and interactions. Deterministic fixtures remain necessary for exact states that live sites cannot reliably provide.

| Fixture | Proposed family |
|---|---|
| F01 | Fixed content, forms, product controls, media, and semantic states. |
| F02 | Repeatable DOM and CSS mutations, stylesheet replacement, shadow roots, and route changes. |
| F03 | Known site-owned light and dark transitions, including repeated detection. |
| F04 | Same- and cross-origin frames, resource grants and revocation, redirects, nested imports, and fail-closed reads. |
| F05 | Preference inheritance, site overrides, preview eligibility, Use My Theme, and discard or recovery. |
| F06 | Product-controlled roles, states, focus, contrast, and accessible recovery. |

These family names describe proposed coverage. They do not claim that fixtures exist or have run.

| Requirement family | Candidate coverage | Fixture family |
|---|---|---|
| Content and documentation | S01–S10, S36–S40, S47–S50 | F01 |
| Commerce | S11–S15 | F01 |
| Forums and social pages | S31–S35 | F02 |
| Dynamic applications and maps | S10, S16–S20, S41–S45 | F02 |
| Native-dark behavior | S01, S21, S32 are candidates only until a public site-owned switch is confirmed | F03 |
| Forms, controls, focus, and recovery | S06–S07, S11–S15, S30, S36–S42, S46 | F01, F06 |
| SVG, charts, and canvas | S18–S20, S23, S26–S30, S43, S45 | F01 |
| Images, video, and audio | S01–S05, S11–S15, S21–S25, S43, S47–S50 | F01 |
| Authorized frames and resource access | No live site is required to expose controlled permission boundaries | F04 |
| Scoped customization and preview | Public sites provide usability context, not a stable preference oracle | F05 |
| WCAG 2.2 AA in product-controlled output | Public pages help attribute regressions; they are not conformance tests | F06 |

The existing [Issue #4 comparison protocol](rendering-comparison-protocol.md) and its evidence provide the starting point. Any changed family or added requirement needs a recorded reason and owner review.

## 4. Corpus handling rules

1. Keep one frozen locale and region for the entire run. Record site-specific language or region settings if a page overrides the browser preference.
2. Pair extension-off and candidate observations on the same recorded URL and visible state. Do not compare different headlines, map layers, chart ranges, or product selections.
3. Preserve an extension-off reference to separate existing site defects from candidate regressions.
4. Record site version or revision when available. For live content, record the title, publication/data timestamp, exact route, and visible landmark.
5. Keep public-site compatibility observations separate from deterministic performance samples. A live page is not a stable replacement for a controlled fixture.
6. Do not enter credentials, purchase data, personal content, or account settings. If a required interaction is behind sign-in or a paywall, record the limitation and leave it NOT_RUN.
7. Owner review at checkpoint F must approve the final pages, region, reserves/replacement rules, and coverage before any final qualification run.
