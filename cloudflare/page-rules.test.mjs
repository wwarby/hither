// What every page of a built site must have before it may go live: SITE=_site node --test page-rules.test.mjs
// build.sh runs it on every build and publish.sh before every release, so a broken rule stops both.
// The same file in every site. Change it in wwarby/claude-config (skills/marketing-site/cloudflare), then copy it round.
// A page that is right to break a rule is named, with the reason, in page-rules.json beside this file:
//   { "no analytics": { "/opened-in-another-app/": "why" } }
import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";

const root = (process.env.SITE ?? "_site").replace(/\/$/, "");
const SCRIPT = /^https:\/\/i\.(unreasonablypopular|wwarby)\.com\/s\.js$/;
const TITLE = 60, DESCRIPTION = 160; // Search results cut them near here

/** How wide search results show it, in letters: Chinese, Japanese and Korean signs take two, marks on a letter none. */
export const width = (text) => [...text.normalize("NFC").replace(/[\p{M}\p{Cf}]/gu, "")].reduce((n, c) => n + (/[\u1100-\u115f\u2e80-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe6f\uff00-\uff60\uffe0-\uffe6]/.test(c) ? 2 : 1), 0);
const NAMED = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " };
const plain = (text) => text.replace(/&(#x?[\da-f]+|\w+);/gi, (all, e) => (e[0] === "#" ? String.fromCodePoint(/^#x/i.test(e) ? parseInt(e.slice(2), 16) : +e.slice(1)) : NAMED[e] ?? all)).replace(/\s+/g, " ").trim();
const tags = (html, name) => html.match(new RegExp(`<${name}\\b(?:"[^"]*"|'[^']*'|[^>"'])*>`, "gi")) ?? [];
const attr = (tag, name) => { const m = new RegExp(`\\s${name}\\s*=\\s*(?:"([^"]*)"|'([^']*)'|([^\\s>]+))`, "i").exec(tag); return m ? plain(m[1] ?? m[2] ?? m[3]) : null; };

export function read(html) {
  const bare = html.replace(/<!--[\s\S]*?-->/g, "");
  const markup = bare.replace(/(<script\b[^>]*>)[\s\S]*?<\/script>/gi, "$1"); // What a script writes isn't the page's own
  const meta = (key) => { const tag = tags(markup, "meta").find((t) => [attr(t, "name"), attr(t, "property")].includes(key)); return tag ? attr(tag, "content") : null; };
  const link = (rel) => tags(markup, "link").filter((t) => attr(t, "rel") === rel);
  return {
    title: plain(/<title\b[^>]*>([\s\S]*?)<\/title>/i.exec(markup)?.[1] ?? ""), description: meta("description") ?? "", robots: meta("robots") ?? "",
    picture: meta("og:image"), viewport: meta("viewport"), canonical: link("canonical").map((t) => attr(t, "href"))[0] ?? null,
    languages: link("alternate").map((t) => attr(t, "hreflang")).filter(Boolean), lang: attr(tags(markup, "html")[0] ?? "", "lang"), headings: tags(markup, "h1").length,
    scripts: tags(markup, "script").filter((t) => SCRIPT.test(attr(t, "src") ?? "")).map((t) => attr(t, "data-site") ?? ""),
    data: [...bare.matchAll(/<script[^>]*application\/ld\+json[^>]*>([\s\S]*?)<\/script>/gi)].map((m) => m[1]),
    withoutAlt: tags(markup, "img").filter((t) => !/\salt(?=[\s=/>])/i.test(t)).length, moved: /<meta[^>]*http-equiv=["']?refresh/i.test(markup),
  };
}

/** Every fault on a page, by rule. `listed` is for a page in the sitemap: only those are meant to be found. */
export function faults(page, url, listed) {
  const out = {}, is = (rule, wrong, what = "") => { if (wrong) out[rule] = what; };
  is("no analytics", page.scripts.length !== 1 || !page.scripts[0], page.scripts.length > 1 ? "there twice" : "");
  is("no title", !page.title);
  is("no viewport", !page.viewport);
  is("no language", !page.lang);
  if (!listed) return out;
  is("long title", width(page.title) > TITLE, `${width(page.title)}: ${page.title}`);
  is("no description", !page.description);
  is("long description", width(page.description) > DESCRIPTION, `${width(page.description)}: ${page.description}`);
  is("hidden from search", /noindex/i.test(page.robots));
  is("canonical isn't its own address", page.canonical !== url, page.canonical);
  is("no sharing picture", !page.picture);
  is("not one main heading", page.headings !== 1, page.headings);
  is("picture without alt", page.withoutAlt, page.withoutAlt);
  is("languages without a default", page.languages.length > 1 && !page.languages.includes("x-default"));
  is("structured data that can't be read", page.data.some((text) => { try { JSON.parse(text); return false; } catch { return true; } }));
  return out;
}

const RULES = ["no analytics", "no title", "long title", "no description", "long description", "hidden from search", "canonical isn't its own address", "no sharing picture", "not one main heading",
  "picture without alt", "languages without a default", "structured data that can't be read", "no viewport", "no language"];

test("the rules catch what they are for", () => {
  const good = (title, description, script = '<script defer src="https://i.unreasonablypopular.com/s.js" data-site="a-site"></script>') => `<html lang="en"><title>${title}</title><meta name="description" content="${description}"><meta name="viewport" content="x">` +
    `<meta property="og:image" content="x"><link rel="canonical" href="https://a.b/">${script}<h1>A</h1></html>`;
  const of = (...words) => Object.keys(faults(read(good(...words)), "https://a.b/", true));
  assert.deepEqual(of("t".repeat(60), "d".repeat(160)), []);
  assert.deepEqual(of("t".repeat(61), "d".repeat(161)), ["long title", "long description"]);
  assert.deepEqual(of("字".repeat(30), "&amp;".repeat(160)), []);
  assert.deepEqual(of("字".repeat(31), "d"), ["long title"]);
  assert.deepEqual(of("t", "d", ""), ["no analytics"]);
  assert.deepEqual(of("t", "d", '<!-- <script src="https://i.unreasonablypopular.com/s.js" data-site="a-site"></script> -->'), ["no analytics"]);
  assert.deepEqual(of("t", "d", '<script src="https://i.unreasonablypopular.com/s.js"></script>'), ["no analytics"]);
});

const sitemap = existsSync(`${root}/sitemap.xml`) ? readFileSync(`${root}/sitemap.xml`, "utf8") : "";
const pathOf = (url) => decodeURIComponent(new URL(url).pathname);
const listed = new Map([...sitemap.matchAll(/<loc>\s*([^<\s]+)\s*<\/loc>/g)].map((m) => [pathOf(m[1]), plain(m[1])]));
const pages = readdirSync(root, { recursive: true }).map(String).filter((f) => f.endsWith(".html") && !/^google[\da-f]+\.html$/.test(f)).map((file) => {
  const path = `/${file}`, names = [path, path.replace(/index\.html$/, ""), path.replace(/\/index\.html$/, ""), path.replace(/\.html$/, "")];
  const name = names.find((n) => listed.has(n));
  return { file, path: name ?? names[1], url: listed.get(name), ...read(readFileSync(`${root}/${file}`, "utf8")) };
}).filter((page) => !page.moved);
const beside = new URL("page-rules.json", import.meta.url);
const allowed = existsSync(beside) ? JSON.parse(readFileSync(beside, "utf8")) : {};

test("the sitemap lists pages, and each is there", () => {
  assert.ok(listed.size, "no sitemap.xml, or it lists nothing");
  const found = new Set(pages.map((page) => page.url));
  assert.deepEqual([...listed.values()].filter((url) => !found.has(url)).slice(0, 10), []);
});
test("every page counts visits for the same site", () => assert.equal(new Set(pages.flatMap((page) => page.scripts)).size, 1));
for (const rule of RULES) {
  test(`no page breaks: ${rule}`, () => {
    const wrong = pages.flatMap((page) => { const found = faults(page, page.url, !!page.url); return rule in found && !allowed[rule]?.[page.path] ? [`${page.path} ${found[rule] ?? ""}`.trim()] : []; });
    assert.ok(!wrong.length, `${wrong.length} pages:\n  ${wrong.slice(0, +(process.env.SHOW ?? 15)).join("\n  ")}`);
  });
}
