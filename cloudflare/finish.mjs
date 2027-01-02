// The last touches to a built site, in every build: node finish.mjs <folder of the built site>
// The same file in every site: change the shared copy of the site template, then copy it round.
//   Styles     go into each page, so a phone draws it without waiting for another file.
//   More apps  takes the place of <!-- more apps --> in a page: six cards, in the page's language, from
//              unreasonablypopular.com/more-apps.json, where the apps, words and pictures are kept and chosen.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { dirname, join, posix, relative } from "node:path";

const HUB = "https://unreasonablypopular.com", MARK = /<!--\s*more apps\s*-->/;
// Where somebody is in the middle of making something, nothing calls them away
const AT_WORK = /(^|\/)(setup|designer|code)\//;
const ALIKE = { nb: "no", nn: "no", pt: "pt-BR", zh: "zh-Hans", "zh-cn": "zh-Hans", "zh-tw": "zh-Hant", iw: "he", in: "id", "es-mx": "es-419" };

/** The key for a page's language: itself, its other name, or its language without the country. */
export function speak(lang, keys) {
  const all = new Map(Object.keys(keys).map((k) => [k.toLowerCase(), k])), tag = lang.toLowerCase(), base = tag.split("-")[0];
  return all.get(tag) ?? (ALIKE[tag] in keys ? ALIKE[tag] : all.get(base) ?? (ALIKE[base] in keys ? ALIKE[base] : undefined));
}

const safe = (text) => text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;");

/** A style sheet ready to stand in a page: no comments, and every address from the site's root. */
export const tidy = (css, folder) => css
  .replace(/\/\*[\s\S]*?\*\//g, "").replace(/\n\s+/g, "\n").replace(/\n{2,}/g, "\n").replace(/^@charset[^;]*;/, "").trim()
  .replace(/url\(\s*(["']?)(?!["']|data:|https?:|\/|#)([^"')]+)\1\s*\)/g, (_, quote, to) => `url(${quote}${posix.join("/", folder, to)}${quote})`);

export function inline(html, page, read) {
  return html.replace(/<link\b[^>]*\brel=["']?stylesheet\b[^>]*>/g, (tag) => {
    const href = /\bhref=["']?([^"'\s>]+)/.exec(tag)?.[1];
    if (!href || /^(https?:)?\/\//.test(href) || /\b(media|disabled|id|onload)\b/.test(tag.replace(/href=["']?[^"'\s>]+/, ""))) return tag;
    const path = posix.join("/", href.startsWith("/") ? "" : posix.dirname(page), href.split("?")[0]), css = read(path);
    return css === null || /@import|<\/style/i.test(css) ? tag : `<style>${tidy(css, posix.dirname(path))}</style>`;
  });
}

// Plain colours made from the page's own, so it sits on any design. A site sets --more-* where it wants something else
const STYLE = `.more-apps{box-sizing:border-box;max-width:var(--more-width,1120px);margin:0 auto;padding:var(--more-pad,64px 20px);font-size:1rem;line-height:1.5;text-align:start;color:var(--more-ink,inherit)}
.more-apps *{box-sizing:border-box}
.more-apps{overflow-wrap:anywhere}.more-apps h2{margin:0 0 24px;font-size:clamp(1.35rem,1.1rem + 1.2vw,1.9rem);line-height:1.2;text-align:start;text-wrap:balance;color:inherit}
.more-apps ul{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(100%,290px),1fr));gap:14px;margin:0;padding:0;list-style:none}
.more-apps li{display:flex;min-width:0;margin:0;padding:0}.more-apps li::before{content:none}
.more-apps li a{display:grid;grid-template-columns:56px minmax(0,1fr);gap:0 14px;align-content:start;width:100%;padding:16px;border:1px solid var(--more-line,color-mix(in srgb,currentColor 16%,transparent));border-radius:18px;background:var(--more-card,color-mix(in srgb,currentColor 5%,transparent));color:inherit;text-decoration:none;transition:background .2s,border-color .2s}
.more-apps li a:hover{background:var(--more-over,color-mix(in srgb,currentColor 10%,transparent));border-color:color-mix(in srgb,currentColor 34%,transparent)}
.more-apps a:focus-visible{outline:2px solid currentColor;outline-offset:3px}
.more-apps img{grid-row:1/span 2;width:56px;height:56px;border-radius:13px;object-fit:contain}
.more-apps b{font-size:1.06rem;font-weight:700;line-height:1.3;align-self:end}
.more-apps small{font-size:.85rem;line-height:1.4}
.more-apps p{grid-column:1/-1;margin:10px 0 0;font-size:.94rem;line-height:1.5;color:inherit;max-width:none}
.more-apps .all{display:inline-block;margin:18px 0 0;padding:8px 0;min-height:44px;line-height:28px;font-weight:600;color:inherit;text-decoration:underline;text-underline-offset:4px}
@media(max-width:600px){.more-apps{padding:var(--more-pad-small,48px 20px)}.more-apps li a{padding:14px}}
@media(prefers-reduced-motion:reduce){.more-apps li a{transition:none}}`;

/** The cards for one page. id: whose site it is. */
export function cards(feed, id, lang) {
  const key = speak(lang, feed.words) ?? "en", words = feed.words[key], byId = new Map(feed.apps.map((app) => [app.id, app]));
  const from = (to) => `href="${HUB === to ? HUB + words.home : to}" data-utm="${id} more-apps"`;
  const one = (app) => {
    const [name, , text] = words.apps[app.id], home = key === "en" ? "/" : app.homes?.[key] ?? "/", out = app.now.length > 0;
    const on = (out ? app.now : app.soon).map((device) => `<bdi>${safe(words.platforms[device])}</bdi>`).join(" · ");
    return `<li><a ${from(app.site + home)}><img src="/more-apps/${app.id}.webp" alt="" width="56" height="56" loading="lazy" decoding="async"><b>${safe(name)}</b><small>${out ? "" : `${safe(words.soon)} · `}${on}</small><p>${safe(text)}</p></a></li>`;
  };
  // A page in a language this list doesn't have gets English, and says so
  const tongue = key === "en" && !/^en\b/i.test(lang) ? ' lang="en" dir="ltr"' : "";
  return `<nav class="more-apps" aria-labelledby="more-apps"${tongue}><h2 id="more-apps">${safe(words.title)}</h2><ul>${feed.shows[id].map((other) => one(byId.get(other))).join("")}</ul><a class="all" ${from(HUB)}>${safe(words.all)}</a></nav>`;
}

// curl, because it goes through whatever a build machine has between it and the internet
function get(address) {
  for (let go = 0; go < 4; go++) try { return execFileSync("curl", ["-fsSL", "-m", "30", address], { maxBuffer: 1e8, stdio: ["ignore", "pipe", "ignore"] }); } catch { /* again */ }
  return null;
}

if (process.argv[1] && import.meta.url.endsWith(process.argv[1].split("/").pop())) {
  const root = process.argv[2].replace(/\/$/, ""), pages = readdirSync(root, { recursive: true }).filter((f) => f.endsWith(".html"));
  const sheets = new Map(), read = (path) => sheets.get(path) ?? sheets.set(path, existsSync(root + path) ? readFileSync(root + path, "utf8") : null).get(path);
  const wanted = pages.filter((page) => !AT_WORK.test(page) && MARK.test(readFileSync(join(root, page), "utf8")));
  let feed = null, id;
  if (wanted.length) {
    const answer = process.env.MORE_APPS ? readFileSync(process.env.MORE_APPS) : get(`${HUB}/more-apps.json`);
    // Live, a missing list would drop the links from every page. Offline on a computer it only leaves them out
    if (!answer && process.env.WORKERS_CI) { console.error(`Can't read ${HUB}/more-apps.json`); process.exit(1); }
    if (answer) {
      feed = JSON.parse(answer);
      const origin = new URL(/<loc>\s*([^<\s]+)/.exec(readFileSync(`${root}/sitemap.xml`, "utf8"))[1]).origin;
      id = feed.apps.find((app) => app.site === origin)?.id ?? (origin === "https://walker.unreasonablypopular.com" ? "walker" : undefined);
      if (!id) { console.error(`${origin} isn't in ${HUB}/more-apps.json`); process.exit(1); }
      mkdirSync(`${root}/more-apps`, { recursive: true });
      for (const other of feed.shows[id]) {
        const picture = process.env.MORE_APPS ? null : get(HUB + feed.apps.find((app) => app.id === other).icon);
        if (picture) writeFileSync(`${root}/more-apps/${other}.webp`, picture);
        else if (!process.env.MORE_APPS) { console.error(`No icon for ${other}`); process.exit(1); }
      }
    } else console.error(`Offline: the pages go without "More apps"`);
  }
  for (const page of pages) {
    const file = join(root, page), was = readFileSync(file, "utf8"), lang = /<html\b[^>]*\blang=["']?([\w-]+)/.exec(was)?.[1] ?? "en";
    const has = feed && MARK.test(was) && !AT_WORK.test(page), styled = inline(was, `/${relative(root, file)}`, read);
    const now = has ? styled.replace("</head>", () => `<style>${STYLE}</style>\n</head>`).replace(MARK, () => cards(feed, id, lang)) : styled.replace(MARK, "");
    if (now !== was) writeFileSync(file, now);
  }
  console.log(`Finished ${pages.length} pages, ${feed ? wanted.length : 0} with more apps`);
}
