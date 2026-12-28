/**
 * 应用元信息：名称、版本兜底、作者、版权与开源许可
 * ------------------------------------------------------------------
 * 版权与许可文案集中在此，应用内「索引设置 → 关于」展示的 MIT 全文
 * 与仓库根目录 LICENSE 保持一致。
 * 版本号以 AppScope/app.json5 的 versionName 为唯一来源：界面运行时通过
 * bundleManager 读取包信息，APP_VERSION_FALLBACK 仅在读取失败时兜底展示
 * （发版时顺手与 app.json5 同步即可，正常构建无需依赖它）。
 */

export const APP_NAME: string = '闪搜 FlashFind';
export const APP_NAME_ZH: string = '闪搜';
export const APP_NAME_EN: string = 'FlashFind';
export const APP_TAGLINE: string = '鸿蒙 PC 本地文件快速搜索工具';

export const APP_VERSION_FALLBACK: string = '1.4.1';

export const APP_AUTHOR: string = 'Allen Gao';
export const APP_AUTHOR_EMAIL: string = 'gaowanlong@gmail.com';
export const APP_AUTHOR_FULL: string = 'Allen Gao <gaowanlong@gmail.com>';
export const APP_COPYRIGHT_YEAR: number = 2026;
export const APP_COPYRIGHT: string = 'Copyright (c) 2026 Allen Gao <gaowanlong@gmail.com>';

export const APP_LICENSE_NAME: string = 'MIT License';
export const APP_LICENSE_TEXT: string = `MIT License

Copyright (c) 2026 Allen Gao <gaowanlong@gmail.com>

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.`;
