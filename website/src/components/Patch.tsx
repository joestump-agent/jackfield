import {useState, type ReactNode} from 'react';
import Link from '@docusaurus/Link';
import clsx from 'clsx';
import styles from './Patch.module.css';

type Route = {id: string; label: string; title: string; text: string; link: string; to: string};

const routes: Route[] = [
  {
    id: 'device',
    label: 'Your server',
    title: 'Connect your server',
    text: 'Enter one address for LiteLLM, Ollama, LM Studio or another OpenAI-compatible server, then test the connection.',
    link: 'Getting started',
    to: '/docs/getting-started',
  },
  {
    id: 'litellm',
    label: 'LiteLLM',
    title: 'Chat through LiteLLM',
    text: 'Reach local models and cloud providers through one server, with web search, MCP tools and Skills.',
    link: 'LiteLLM setup',
    to: '/docs/litellm',
  },
  {
    id: 'ollama',
    label: 'Ollama',
    title: 'Chat with Ollama',
    text: 'Connect straight to open models that run on your own hardware.',
    link: 'Ollama setup',
    to: '/docs/ollama',
  },
  {
    id: 'other',
    label: 'Other',
    title: 'Chat with another server',
    text: 'Use LM Studio, or any server with OpenAI-compatible model list and chat endpoints.',
    link: 'Connect a server',
    to: '/docs/getting-started#chat-with-your-server',
  },
];

// The proportions come from the Jackfield icon: 280 between jacks, 84 and 48 for a ring,
// 168 for the patch and 42 for the hole at each end.
const pitch = 280;
const columns = 5;
const rows = 4;
const at = (cell: number) => pitch / 2 + cell * pitch;
const bottom = at(rows - 1);

const jacks = Array.from({length: columns * rows}, (_, index) => ({
  column: index % columns,
  row: Math.floor(index / columns),
}));

/** A jackfield that patches "Your chat" to the place where the model runs. */
export default function Patch(): ReactNode {
  const [selected, setSelected] = useState(1);
  // The patch is complete on load and only moves in answer to a choice.
  const [moved, setMoved] = useState(false);
  const column = selected + 1;
  const route = routes[selected];

  return (
    <div className={styles.patch}>
      <fieldset className={styles.field}>
        <legend className={styles.legend}>Where your models run</legend>
        <div className={styles.labels}>
          {routes.map(({id, label}, index) => (
            <label key={id} className={styles.label}>
              <input
                type="radio"
                name="route"
                value={id}
                checked={index === selected}
                onChange={() => {
                  setSelected(index);
                  setMoved(true);
                }}
              />
              <span>{label}</span>
            </label>
          ))}
        </div>
        <svg className={styles.jacks} viewBox={`0 0 ${columns * pitch} ${rows * pitch}`} aria-hidden="true">
          {jacks.map((jack) => {
            // As in the icon, the jack inside the bend is live and there is none behind the bend.
            if (jack.column === column && jack.row === rows - 1) return null;
            const live = jack.column === column - 1 && jack.row === rows - 2;
            return (
              <circle
                key={`${jack.column}-${jack.row}`}
                className={live ? styles.live : styles.jack}
                cx={at(jack.column)}
                cy={at(jack.row)}
                r={66}
              />
            );
          })}
          <path
            key={column}
            className={clsx(styles.route, moved && styles.moved)}
            pathLength={1}
            d={`M${at(0)} ${bottom}H${at(column - 1)}A${pitch} ${pitch} 0 0 0 ${at(column)} ${bottom - pitch}V${at(0)}`}
          />
          <circle className={styles.hole} cx={at(0)} cy={bottom} r={42} />
          <circle className={styles.hole} cx={at(column)} cy={at(0)} r={42} />
        </svg>
        <span className={styles.source}>Your chat</span>
      </fieldset>
      <div className={styles.detail} aria-live="polite">
        <p className={styles.title}>{route.title}</p>
        <p>
          {route.text} <Link to={route.to}>{route.link}</Link>
        </p>
      </div>
    </div>
  );
}
