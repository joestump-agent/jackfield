import type {ComponentType, ReactNode} from 'react';
import Link from '@docusaurus/Link';
import useBaseUrl from '@docusaurus/useBaseUrl';
import useDocusaurusContext from '@docusaurus/useDocusaurusContext';
import Layout from '@theme/Layout';
import clsx from 'clsx';

import WordmarkLight from '@site/../assets/branding/wordmark-light.svg';
import WordmarkDark from '@site/../assets/branding/wordmark-dark.svg';
import iconDefault from '@site/../openclient-llm/Shared/Resources/Icons/Jackfield/Default.png';
import iconMidnight from '@site/../openclient-llm/Shared/Resources/Icons/Jackfield/Midnight.png';
import iconMono from '@site/../openclient-llm/Shared/Resources/Icons/Jackfield/Mono.png';
import iconOcean from '@site/../openclient-llm/Shared/Resources/Icons/Jackfield/Ocean.png';
import iconTerminal from '@site/../openclient-llm/Shared/Resources/Icons/Jackfield/Terminal.png';

import Patch from '@site/src/components/Patch';
import {ServersFigure, SkillsFigure, StackFigure, ToolSearchFigure} from '@site/src/components/Figures';
import styles from './index.module.css';

type MainFeature = {title: string; text: string; link: string; to: string; Figure: ComponentType};

const mainFeatures: MainFeature[] = [
  {
    title: 'The models you run',
    text: 'Connect to Ollama, vLLM, llama.cpp or LM Studio, or put them all behind LiteLLM. Cloud providers can sit in the same list if you add them.',
    link: 'Getting started',
    to: '/docs/getting-started',
    Figure: StackFigure,
  },
  {
    title: 'Personal MCP servers',
    text: 'Connect the app straight to your MCP servers over HTTP. For each tool, choose whether it runs freely, asks first or is blocked.',
    link: 'Add an MCP server',
    to: '/docs/mcp-servers',
    Figure: ServersFigure,
  },
  {
    title: 'LiteLLM Skills',
    text: 'Turn on Skills from your LiteLLM server and use them in your chats. Files that a Skill creates are attached to the reply.',
    link: 'Use Skills',
    to: '/docs/skills',
    Figure: SkillsFigure,
  },
  {
    title: 'Tool search',
    text: 'Keep many MCP tools turned on. The model searches for the ones it needs, which leaves more room for your chat.',
    link: 'How tool search works',
    to: '/docs/mcp-servers#tool-search',
    Figure: ToolSearchFigure,
  },
];

const icons = [
  {name: 'Default', src: iconDefault},
  {name: 'Midnight', src: iconMidnight},
  {name: 'Mono', src: iconMono},
  {name: 'Ocean', src: iconOcean},
  {name: 'Terminal', src: iconTerminal},
];

type Feature = {title: string; text: string; link?: string; to?: string};

const features: Feature[] = [
  {
    title: 'Search with SearXNG',
    text: 'Put SearXNG behind LiteLLM, and models can search the web without an API key.',
  },
  {
    title: 'A direct line',
    text: 'There is no Jackfield server. Messages go from the app to your server, keys stay in the Keychain, and there are no analytics.',
  },
  {
    title: 'Voice',
    text: 'Say your message and listen to the answer. Speech models on your own server connect directly or through LiteLLM.',
  },
  {
    title: 'Photos and PDFs',
    text: 'Attach a picture or a document and ask about it. Pictures need a model that can see images.',
  },
  {
    title: 'New images',
    text: 'Ask for a picture in any chat when your stack has a model that makes them.',
  },
  {
    title: 'Memory',
    text: 'Tell the app something once and later chats will know it. Every saved item can be edited or deleted.',
  },
  {
    title: 'iCloud sync',
    text: 'Start on your phone and carry on at your Mac. Sync is off until you turn it on.',
  },
  {
    title: 'Quick ways in',
    text: 'Begin from a widget, Control Center, Siri, the Share Sheet or the Mac menu bar.',
  },
  {
    title: 'kagent agents',
    text: 'Sign in to a kagent server and chat with its agents. Their sessions stay on that server.',
    link: 'Connect kagent',
    to: '/docs/kagent',
  },
  {
    title: 'Your device',
    text: 'Models can read your location, contacts and reminders, and set a reminder, once you allow each one.',
    link: 'Built-in tools',
    to: '/docs/built-in-tools',
  },
  {
    title: 'Scheduled prompts',
    text: 'A model can set a prompt to run later or on a schedule, and a notification brings you the answer.',
  },
  {
    title: 'See the work',
    text: 'Each round of a tool run shows the thinking and every call, with its arguments and result.',
  },
];

function Hero({github}: {github: string}): ReactNode {
  return (
    <header className={clsx('container', styles.hero)}>
      <div className={styles.intro}>
        <h1 className={styles.wordmark} aria-label="Jackfield">
          <WordmarkLight className={styles.onLight} aria-hidden="true" />
          <WordmarkDark className={styles.onDark} aria-hidden="true" />
        </h1>
        <p className={styles.tagline}>Patch through to the model you want.</p>
        <p className={styles.lead}>
          Jackfield is a free chat app for iPhone, iPad and Mac. It connects to the AI stack you host: your gateway, your
          models, your search and your tools.
        </p>
        <div className={styles.actions}>
          <Link className="button button--primary button--lg" to="/docs/getting-started">
            Get started
          </Link>
          <Link className="button button--secondary button--lg" href={github}>
            View on GitHub
          </Link>
        </div>
        <p className={styles.note}>
          For iOS 26.5, iPadOS 26.5 and macOS 26.6 or later. There is no download yet, so you{' '}
          <Link to="/docs/build-from-source">build it from source</Link>.
        </p>
      </div>
      <Patch />
    </header>
  );
}

function Features(): ReactNode {
  return (
    <section className="container" aria-labelledby="features">
      <h2 id="features" className={styles.heading}>
        What you can connect
      </h2>
      <div className={styles.panel}>
        {mainFeatures.map(({title, text, link, to, Figure}) => (
          <article key={title} className={styles.mainTile}>
            <Figure />
            <h3>{title}</h3>
            <p>{text}</p>
            <Link to={to}>{link}</Link>
          </article>
        ))}
        <article className={clsx(styles.mainTile, styles.iconTile)}>
          <div>
            <h3>Five app icons</h3>
            <p>Pick the one you like on iPhone and iPad.</p>
          </div>
          <ul className={styles.icons}>
            {icons.map(({name, src}) => (
              <li key={name}>
                <img src={src} alt="" width={72} height={72} loading="lazy" />
                {name}
              </li>
            ))}
          </ul>
        </article>
        {features.map(({title, text, link, to}) => (
          <article key={title} className={styles.tile}>
            <h3>{title}</h3>
            <p>{text}</p>
            {link && to && <Link to={to}>{link}</Link>}
          </article>
        ))}
      </div>
    </section>
  );
}

function Screens(): ReactNode {
  return (
    <section className={clsx('container', styles.screens)} aria-labelledby="start">
      <div>
        <h2 id="start" className={styles.heading}>
          Start chatting
        </h2>
        <ol className={styles.steps}>
          <li>
            <h3>Build the app</h3>
            <p>
              Clone the repository and run it from Xcode.{' '}
              <Link to="/docs/build-from-source">Build from source</Link>
            </p>
          </li>
          <li>
            <h3>Connect your server</h3>
            <p>
              Enter its address and test it, then pick one of the models it reports.{' '}
              <Link to="/docs/getting-started">Getting started</Link>
            </p>
          </li>
          <li>
            <h3>Send a message</h3>
            <p>Replies appear as the model writes them, with formatted text and code blocks.</p>
          </li>
        </ol>
        <p className={styles.note}>
          There are no purchases or subscriptions, and you do not need an account. If you add a cloud provider to your
          server, it may charge for usage.
        </p>
      </div>
      <div className={styles.phones}>
        <img
          src={useBaseUrl('/img/chat.webp')}
          alt="A chat in which a local model answers with a highlighted block of Swift code and a short explanation."
          width={660}
          height={1434}
          loading="lazy"
        />
        <img
          src={useBaseUrl('/img/tools.webp')}
          alt="A chat in which a local model searches earlier chats, reads the time and sets a reminder, with each tool call shown in the transcript."
          width={660}
          height={1434}
          loading="lazy"
        />
      </div>
    </section>
  );
}

function OpenSource({github}: {github: string}): ReactNode {
  return (
    <section className={clsx('container', styles.openSource)} aria-labelledby="open-source">
      <h2 id="open-source" className={styles.heading}>
        Free to use, read and change
      </h2>
      <p>
        Jackfield is free software under the GNU Affero General Public License v3.0. You can read the code,{' '}
        <Link href={`${github}/issues`}>report a problem</Link> or{' '}
        <Link href={`${github}/blob/develop/CONTRIBUTING.md`}>contribute a change</Link>.
      </p>
      <p>
        It is a modified version of <Link href="https://github.com/artcc/openclient-llm">OpenClient</Link> by Arturo
        Carretero Calvo. It is maintained separately, and Arturo is not responsible for it.
      </p>
    </section>
  );
}

export default function Home(): ReactNode {
  const {siteConfig} = useDocusaurusContext();
  const {github, description} = siteConfig.customFields as {github: string; description: string};

  return (
    <Layout title="AI chat for iPhone, iPad and Mac" description={description}>
      <main>
        <Hero github={github} />
        <Features />
        <Screens />
        <OpenSource github={github} />
      </main>
    </Layout>
  );
}
