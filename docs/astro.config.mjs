import { defineConfig } from 'astro/config';
import starlight from '@astrojs/starlight';

const site = process.env.SITE_URL || 'https://jue.github.io';
const rawBase = process.env.BASE_PATH || '/';
const base = rawBase === '/' ? '/' : `/${rawBase.replace(/^\/+|\/+$/g, '')}`;

export default defineConfig({
  site,
  base,
  integrations: [
    starlight({
      title: 'MiniBeam 微束',
      description:
        'MiniBeam（微束）是一款原生 macOS 开发工具，采用轻量菜单栏快捷面板 + 独立桌面控制台弹窗设计，提供远程微信小程序一键单向镜像同步、远程端口本地隧道（localhost:端口 / 仅端口隧道）与微信开发者工具自动预览。',
      defaultLocale: 'root',
      locales: {
        root: {
          label: '简体中文',
          lang: 'zh-CN',
        },
      },
      logo: {
        src: './public/app-icon.svg',
        alt: 'MiniBeam',
      },
      favicon: '/app-icon.svg',
      social: [
        {
          icon: 'github',
          label: 'GitHub',
          href: 'https://github.com/jue/MiniBeam',
        },
      ],
      editLink: {
        baseUrl: 'https://github.com/jue/MiniBeam/edit/main/docs/',
      },
      customCss: ['./src/styles/starlight-custom.css'],
      components: {
        ThemeProvider: './src/components/ThemeProvider.astro',
        ThemeSelect: './src/components/ThemeToggle.astro',
      },
      sidebar: [
        {
          label: '快速上手',
          items: [
            { label: '简介与适用场景', slug: 'guides/introduction' },
            { label: '安装与首次启动', slug: 'guides/installation' },
            { label: '3 分钟快速开始', slug: 'guides/quick-start' },
          ],
        },
        {
          label: '使用文档',
          items: [
            { label: '项目配置与框架预设', slug: 'manual/projects' },
            { label: '远程端口本地隧道', slug: 'manual/port-forwarding' },
            { label: 'SSH 连接与认证方式', slug: 'manual/ssh-auth' },
            { label: '微信开发者工具联动', slug: 'manual/wechat-devtools' },
            { label: '菜单栏面板与桌面控制台', slug: 'manual/menubar-and-settings' },
          ],
        },
        {
          label: '进阶与排障',
          items: [
            { label: '工作原理与安全架构', slug: 'reference/architecture' },
            { label: '常见问题与故障排查', slug: 'reference/troubleshooting' },
            { label: '从源码构建与发布', slug: 'reference/development' },
          ],
        },
      ],
    }),
  ],
});
