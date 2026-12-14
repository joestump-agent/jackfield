import type {SidebarsConfig} from '@docusaurus/plugin-content-docs';

const sidebars: SidebarsConfig = {
  docs: [
    'getting-started',
    'on-device-models',
    {
      type: 'category',
      label: 'Your own server',
      collapsible: false,
      items: ['litellm', 'ollama'],
    },
    {
      type: 'category',
      label: 'Tools and skills',
      collapsible: false,
      items: ['mcp-servers', 'skills'],
    },
    'build-from-source',
  ],
};

export default sidebars;
