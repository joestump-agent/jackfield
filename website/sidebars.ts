import type {SidebarsConfig} from '@docusaurus/plugin-content-docs';

const sidebars: SidebarsConfig = {
  docs: [
    'getting-started',
    {
      type: 'category',
      label: 'Your stack',
      collapsible: false,
      items: ['litellm', 'ollama', 'kagent'],
    },
    {
      type: 'category',
      label: 'Tools and skills',
      collapsible: false,
      items: ['mcp-servers', 'built-in-tools', 'skills'],
    },
    'build-from-source',
  ],
};

export default sidebars;
