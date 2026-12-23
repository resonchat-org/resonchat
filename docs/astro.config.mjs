// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

const repository = 'https://github.com/resonchat-org/resonchat';

export default defineConfig({
  site: 'https://resonchat-org.github.io',
  base: '/resonchat',
  trailingSlash: 'always',
  integrations: [
    starlight({
      title: 'ResonChat',
      logo: { src: '../app/assets/icons/resonchat_logo.svg' },
      favicon: '/favicon.png',
      social: [{ icon: 'github', label: 'GitHub', href: repository }],
      editLink: { baseUrl: repository + '/edit/main/docs/' },
      customCss: ['./src/styles/theme.css'],
      sidebar: [
        {
          label: 'Get started',
          items: [{ slug: '' }, { autogenerate: { directory: 'getting-started' } }],
        },
        {
          label: 'Development',
          items: [{ autogenerate: { directory: 'development' } }],
        },
        {
          label: 'Reference',
          items: [
            'reference/code',
            {
              label: 'Protocol specifications',
              items: [{ autogenerate: { directory: 'reference/protocols' } }],
            },
            'reference/licensing',
          ],
        },
      ],
    }),
  ],
});
