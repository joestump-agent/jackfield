import {themes as prismThemes} from 'prism-react-renderer';
import type {Config} from '@docusaurus/types';
import type * as Preset from '@docusaurus/preset-classic';

// Where the site lives. Renaming the repository only needs a change to these two values.
// For a custom domain, set SITE_URL and SITE_BASE_URL when building.
const owner = 'joestump-agent';
const repository = 'openclient-llm';

const url = process.env.SITE_URL ?? `https://${owner}.github.io`;
const baseUrl = process.env.SITE_BASE_URL ?? `/${repository}/`;
const github = `https://github.com/${owner}/${repository}`;

const description =
  'Jackfield is a free chat app for iPhone, iPad and Mac that connects you to a model on your device or on a server you pick, such as LiteLLM or Ollama.';

const config: Config = {
  title: 'Jackfield',
  tagline: 'Patch through to the model you want.',
  favicon: 'assets/icon.svg',
  url,
  baseUrl,
  trailingSlash: true, // Matches how GitHub Pages serves folders, so links do not redirect.
  organizationName: owner,
  projectName: repository,
  customFields: {github, description},

  future: {v4: true, faster: true},

  onBrokenLinks: 'throw',
  onBrokenAnchors: 'throw',
  onDuplicateRoutes: 'throw',
  markdown: {
    format: 'detect',
    hooks: {onBrokenMarkdownLinks: 'throw', onBrokenMarkdownImages: 'throw'},
  },

  // `../docs` holds the privacy policy and terms, in the paths the app opens, plus the
  // icon and font. It is copied to the site root as is, so there is only one copy to edit.
  staticDirectories: ['static', '../docs'],

  headTags: [
    {
      tagName: 'link',
      attributes: {rel: 'apple-touch-icon', sizes: '180x180', href: `${baseUrl}assets/icon_radius.png`},
    },
  ],

  i18n: {defaultLocale: 'en', locales: ['en']},

  presets: [
    [
      'classic',
      {
        docs: {
          sidebarPath: './sidebars.ts',
          editUrl: `${github}/edit/develop/website/`,
        },
        blog: false,
        theme: {customCss: './src/css/custom.css'},
      } satisfies Preset.Options,
    ],
  ],

  themeConfig: {
    image: 'assets/icon_radius.png',
    metadata: [{name: 'twitter:card', content: 'summary'}],
    colorMode: {respectPrefersColorScheme: true},
    navbar: {
      title: 'Jackfield',
      logo: {alt: '', src: 'assets/icon.svg', width: 32, height: 32},
      items: [
        {type: 'docSidebar', sidebarId: 'docs', position: 'left', label: 'Docs'},
        {href: github, label: 'GitHub', position: 'right'},
      ],
    },
    footer: {
      links: [
        {
          title: 'Docs',
          items: [
            {label: 'Getting started', to: '/docs/getting-started'},
            {label: 'On-device models', to: '/docs/on-device-models'},
            {label: 'MCP servers', to: '/docs/mcp-servers'},
            {label: 'Build from source', to: '/docs/build-from-source'},
          ],
        },
        {
          title: 'Project',
          items: [
            {label: 'Source code', href: github},
            {label: 'Report a problem', href: `${github}/issues`},
            {label: 'License', href: `${github}/blob/main/LICENSE`},
          ],
        },
        {
          title: 'Legal',
          items: [
            // Static files from `../docs`, so the router must not handle them.
            {label: 'Privacy policy', to: 'pathname:///privacy.html', target: '_self'},
            {label: 'Terms of service', to: 'pathname:///terms.html', target: '_self'},
          ],
        },
      ],
      copyright: `Based on <a href="https://github.com/artcc/openclient-llm">OpenClient</a> by Arturo Carretero Calvo. Free software under the <a href="${github}/blob/main/LICENSE">AGPL v3.0</a>.`,
    },
    prism: {
      theme: prismThemes.github,
      darkTheme: prismThemes.oneDark,
      additionalLanguages: ['bash', 'yaml'],
    },
  } satisfies Preset.ThemeConfig,
};

export default config;
