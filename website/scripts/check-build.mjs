// Checks the built site for things the Docusaurus link checker does not cover:
// the legal pages the app opens, links in copied static pages, and third-party requests.
import {existsSync, readFileSync, readdirSync, statSync} from 'node:fs';
import {dirname, join, relative, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';

const website = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const build = join(website, 'build');
const constants = join(website, '../openclient-llm/Shared/Core/Utils/Constants.swift');
const errors = [];

// The app falls back to English, so its language list decides which pages must exist.
const list = readFileSync(constants, 'utf8').match(/supportedLegalLanguages[^=]*=\s*\[([^\]]*)\]/)?.[1] ?? '';
const languages = [...list.matchAll(/"(\w+)"/g)].map((match) => match[1]);
if (languages.length === 0) errors.push('No legal languages found in Constants.swift');

const required = [
  'index.html',
  'privacy.html',
  'terms.html',
  ...languages.flatMap((code) => [`legal/privacy-app-${code}.html`, `legal/terms-app-${code}.html`]),
];
for (const file of required) {
  if (!existsSync(join(build, file))) errors.push(`Missing page: ${file}`);
}

const files = readdirSync(build, {recursive: true})
  .map((name) => join(build, name))
  .filter((name) => statSync(name).isFile());

// Docusaurus writes absolute links that start with the base URL.
const home = readFileSync(join(build, 'index.html'), 'utf8');
const baseUrl = home.match(/href="?([^"\s>]*)assets\/icon\.svg/)?.[1] ?? '/';

// The app opens the legal pages on this site, so its address must follow the site's. A build for another address sets
// SITE_URL or SITE_BASE_URL and skips this.
const appSite = readFileSync(constants, 'utf8').match(/static let website = URL\(string: "([^"]+)"\)/)?.[1];
const siteUrl = home.match(/rel="?canonical"? href="?([^"\s>]+)/)?.[1];
if (!process.env.SITE_URL && !process.env.SITE_BASE_URL && appSite !== siteUrl) {
  errors.push(`Constants.URLs.website is ${appSite}, but the site is at ${siteUrl}`);
}

const exists = (target) =>
  [target, `${target}.html`, join(target, 'index.html')].some((name) => existsSync(name) && statSync(name).isFile());

for (const file of files.filter((name) => name.endsWith('.html'))) {
  const html = readFileSync(file, 'utf8');
  const page = relative(build, file);

  for (const [, , double, bare] of html.matchAll(/\s(href|src)=(?:"([^"]*)"|([^\s>"]+))/g)) {
    const link = (double ?? bare).split(/[?#]/)[0];
    if (!link || /^(?:[a-z]+:|\/\/)/i.test(link)) continue;
    const target = link.startsWith(baseUrl)
      ? join(build, link.slice(baseUrl.length))
      : link.startsWith('/')
        ? null
        : resolve(dirname(file), link);
    if (!target || !exists(target)) errors.push(`${page}: broken link ${link}`);
  }

  // Anything the browser loads by itself must come from this site.
  for (const [tag] of html.matchAll(/<(?:script|img|iframe|source|video|audio|link)\b[^>]*>/gi)) {
    if (/^<link/i.test(tag) && !/rel="?(?:stylesheet|preload|prefetch|preconnect|dns-prefetch|icon|modulepreload)/i.test(tag)) {
      continue;
    }
    if (/\s(?:src|srcset|href)="?(?:https?:)?\/\//i.test(tag)) errors.push(`${page}: third-party request ${tag}`);
  }
}

for (const file of files.filter((name) => name.endsWith('.css'))) {
  if (/(?:url\(|@import)\s*["']?(?:https?:)?\/\//i.test(readFileSync(file, 'utf8'))) {
    errors.push(`${relative(build, file)}: third-party request`);
  }
}

if (errors.length > 0) {
  console.error([...new Set(errors)].join('\n'));
  process.exit(1);
}
console.log(`Checked ${files.length} files, including legal pages in ${languages.length} languages.`);
