import type {ReactNode} from 'react';
import styles from './Figures.module.css';

// Flat pictures for the main features, drawn with the parts of the Jackfield icon:
// rings for jacks, a thick blue bar for a patch, green for the one that is live.

const Jack = ({x, y, live = false}: {x: number; y: number; live?: boolean}) => (
  <circle className={live ? styles.live : styles.jack} cx={x} cy={y} r={11} />
);

const Figure = ({children}: {children: ReactNode}) => (
  <svg className={styles.figure} viewBox="0 0 320 128" aria-hidden="true">
    {children}
  </svg>
);

/** The whole patch stays inside the outline, which stands for your stack. */
export const StackFigure = () => (
  <Figure>
    <rect className={styles.outline} x={4} y={4} width={180} height={120} rx={20} />
    <path className={styles.patch} d="M40 92H100A44 44 0 0 0 144 48V40" />
    <circle className={styles.hole} cx={40} cy={92} r={7} />
    <circle className={styles.hole} cx={144} cy={40} r={7} />
    <Jack x={40} y={40} />
    <Jack x={92} y={40} live />
    <Jack x={228} y={40} />
    <Jack x={280} y={40} />
    <Jack x={228} y={92} />
    <Jack x={280} y={92} />
  </Figure>
);

/** One patch from the app to each server, with nothing between. */
export const ServersFigure = () => (
  <Figure>
    <path className={styles.thin} d="M28 64H292M72 64A22 22 0 0 0 94 42A22 22 0 0 1 116 20H292M72 64A22 22 0 0 1 94 86A22 22 0 0 0 116 108H292" />
    <circle className={styles.node} cx={28} cy={64} r={24} />
    <circle className={styles.hole} cx={28} cy={64} r={8} />
    {[20, 64, 108].map((y) => (
      <circle key={y} className={y === 64 ? styles.liveEnd : styles.end} cx={292} cy={y} r={12} />
    ))}
  </Figure>
);

/** Skills in a list, some of them on. */
export const SkillsFigure = () => (
  <Figure>
    {[true, false, true].map((on, index) => {
      const y = 8 + index * 40;
      return (
        <g key={y}>
          <rect className={on ? styles.lineOn : styles.line} x={4} y={y + 11} width={[150, 190, 120][index]} height={10} rx={5} />
          <rect className={on ? styles.switchOn : styles.switch} x={244} y={y} width={64} height={32} rx={16} />
          <circle className={styles.hole} cx={on ? 292 : 260} cy={y + 16} r={10} />
        </g>
      );
    })}
  </Figure>
);

/** Many tools, and only the two that the chat needs. */
export const ToolSearchFigure = () => (
  <Figure>
    {Array.from({length: 27}, (_, index) => {
      const column = index % 9;
      const row = Math.floor(index / 9);
      const found = index === 12 || index === 13;
      return found ? null : <Jack key={index} x={16 + column * 36} y={24 + row * 40} />;
    })}
    <path className={styles.patch} d="M124 64H160" />
    <circle className={styles.hole} cx={124} cy={64} r={7} />
    <circle className={styles.hole} cx={160} cy={64} r={7} />
  </Figure>
);
