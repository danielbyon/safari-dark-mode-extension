# Rendering qualification corpus proposal

**Status:** C–E corpus proposal for owner review. The proposed size remains 50 sites. Entries are candidates, not a frozen or owner-approved corpus; no candidate has been qualified.

## 1. Proposed locale and run conditions

Propose one public-site locale and region for comparable captures: locale en-US, region United States, with America/Los_Angeles recorded as the local time zone when a page or schedule depends on time. This is a proposal for checkpoint F, not an accepted owner decision.

Run logged out, without personal browsing data, and without creating or changing accounts. Keep the same browser/device region and locale for paired observations. Record the exact final URL, date, page title or visible landmark, consent state, site theme, settings, viewport, zoom, and cache/network condition. Do not bypass an access control, paywall, consent choice, or regional restriction.

The entries below are live public pages, so they can change between runs. For a changing feed or data view, record the exact item, timestamp, route, and visible state used for the paired comparison. If a page is unavailable, requires sign-in, changes materially, or cannot be returned to the same state, mark that case NOT_RUN or record a deviation. Do not replace a case after seeing a result.

Anonymous public-page spot checks inform candidate selection; they are not Safari-extension qualification. The browser and OS build were not recorded, so repeat these observations in the pinned qualification environment before relying on them. On 2026-12-05, Wikipedia's Color vision page showed its Appearance control while signed out; selecting Dark visibly changed the page palette, and selecting Light restored it. An independent anonymous check of [Wikipedia's pinned Pizza revision](https://en.wikipedia.org/w/index.php?title=Pizza&oldid=1387307227) also selected the site's Dark control and observed a dark page background. MDN's input reference exposed a Light/Dark control and changed its page theme when Dark was selected. DuckDuckGo's public results page at a dark-theme URL rendered a dark background with a Themes control. These are actual site behaviors, not conclusions from theme documentation.

The same spot checks found public Amazon product results while signed out, a Bing results page with its search field, and the W3Schools Tryit example with a nested YouTube player titled “Bohemian Rhapsody | Muppet Music Video | Muppets” and a Play video control. A Google Search request returned a 429 page; Walmart showed a robot challenge; eBay returned 403; and Reddit showed a CAPTCHA. Do not bypass these controls. If they persist in qualification, record the affected case NOT_RUN and do not count the blocked page as anonymous coverage. None of these observations establishes extension transformation quality or Safari frame authorization.

## 2. Candidate sites

Tags name the behavior to inspect; they do not claim that the page passed or even exposed that behavior. Check URL availability, consent requirements, and the exact interaction during the later qualification work. Use the same page state for extension-off and candidate observations.

| ID | Site and candidate page | Proposed path through the page | Coverage tags |
|---|---|---|---|
| S01 | [Wikipedia — Pizza, pinned revision](https://en.wikipedia.org/w/index.php?title=Pizza&oldid=1387307227) | Read the lead, open one identified illustration, follow a section anchor, return, and compare the site-owned Light and Dark appearance settings while logged out. | Everyday article, navigation, image, anonymous native-dark behavior observed |
| S02 | [Encyclopaedia Britannica — Color vision](https://www.britannica.com/science/color-vision) | Read the introduction, follow an in-page heading, and inspect the article image and links without signing in. | Article, image, access-wall risk |
| S03 | [The Guardian — World](https://www.theguardian.com/world) | Record one visible lead story, open it, follow an in-article link, and return to the same recorded URL. | Editorial, dynamic feed, navigation |
| S04 | [NPR — News](https://www.npr.org/sections/news/) | Open a recorded story, inspect its text and any embedded media, then return to the section. | Editorial, media, dynamic feed |
| S05 | [CBC — News](https://www.cbc.ca/news) | Open a recorded story, scroll through the article, and inspect its page controls and embedded media. | Editorial, dynamic feed, media |
| S06 | [MDN — HTML input element](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/input) | Compare the site-owned Light and Dark appearance settings, navigate to the input-types table, and keyboard-focus a control or link. | Documentation, forms, controls, focus, anonymous native-dark behavior observed |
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
| S20 | [DuckDuckGo — privacy, dark theme](https://duckduckgo.com/?q=privacy&kae=d) | Record the query and rendered theme, inspect the public results, and return to the same page. | Mainstream search, dynamic results, anonymous native-dark behavior observed |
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
| S39 | [W3Schools Tryit — YouTube iframe](https://www.w3schools.com/html/tryit.asp?filename=tryhtml_youtubeiframe) | Inspect the public HTML example and its rendered YouTube player; do not play, sign in, save, or publish. | Embedded third-party media, cross-origin frame, public reproducible case |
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

## 3. Proposed balance and coverage

The revised 50-site proposal retains two map cases, one scientific-data chart, and one government information page. It replaces several overlapping map, government, and scientific-data entries with three search engines, three large retailers including Amazon, and five everyday browsing tasks. The distribution is a proposal, not a claim that these services are stable, accessible, or suitable on every supported build.

| Candidate group | Proposed cases |
|---|---|
| Search | S18–S20 |
| Commerce | S11–S15, S27–S28 |
| Maps | S16–S17 |
| Government information | S36 |
| Scientific-data chart | S26 |
| Everyday browsing | S29–S30, S32, S37–S38 |
| Public native-dark behavior observed | S01, S06, S20 |
| Public embedded content observed | S39 |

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
| Public embedded content | S39 renders a public YouTube player inside the W3Schools example frame | F04 |
| Authorized frames and resource access | A public embed provides browsing context only; it does not replace controlled permission boundaries | F04 |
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
7. At checkpoint F, approve and freeze a versioned corpus manifest before qualification. Record the version, page IDs, exact routes, locale/region, weights, coverage tags, and reserve cases in that manifest.
8. After freeze, changes apply only to a new corpus version. A one-for-one replacement with equivalent coverage increments the minor version; a change to coverage, weights, or acceptance scope increments the major version. The owner must approve the reason, old-to-new mapping, and new version before a replacement is exercised.
9. Preserve every version and every case result, including FAIL, INCONCLUSIVE, and NOT_RUN with its reason. A site that becomes unavailable remains in its original version with its recorded disposition; a later version may add a replacement only for a documented reason independent of the result. Never substitute a passing case to erase or relabel a failure. A prior FAIL remains failed until the defect is corrected and the applicable failed condition is requalified; a new corpus version alone cannot turn it into PASS.
