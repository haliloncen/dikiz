// Product facts used across the site. Messages and docs never spell these out: they use {app}, {macos}, {tap},
// {group}, {bundle} and {version}, which src/i18n/t.ts and src/data/docs-html.ts replace with the values from this file.
export const product = {
  name: 'Dikiz',
  site: 'https://dikiz.halil.works',
  /** Minimum supported macOS version. */
  macos: '26',
  /** The version the site names (the download button's words, the disk image's name, the changelog, the structured data).
   *  It is bumped in the pull request that brings the release notes; release.yml refuses a tag it does not match
   *  (docs/ci.md, "Cutting a release"). */
  version: '1.0.0',
  /** Homebrew cask coordinates: `brew install --cask haliloncen/tap/dikiz`. */
  tap: 'haliloncen/tap/dikiz',
  /** The public repository: source, issues and the releases with the disk image. */
  repo: 'https://github.com/haliloncen/dikiz',
  /** Identifiers of the app. */
  bundle: 'works.halil.dikiz',
  group: '3XSUL2TZW6.works.halil.dikiz',
  author: 'Halil Öncen',
  authorSite: 'https://halil.works',
  /** localStorage key under which the chosen look is saved. */
  storage: 'dikiz.appearance',
};

/** The disk image's file name, as scripts/release/release.sh names it (`Dikiz-<version>.dmg`). */
export const diskImage = `${product.name}-${product.version}.dmg`;

/** Where the download buttons point: the page of the release GitHub marks Latest, with its disk image (as Zembil's site
 *  does). The address never names a version, so it keeps working while the site's `version` and the Latest release
 *  differ: before the first release (GitHub shows the releases list), and between a version bump and its release. */
export const downloadHref = `${product.repo}/releases/latest`;

/** The licence of the source code (Apache 2.0, the same as Zembil's): its name as people read it, its SPDX
 *  id, and the LICENSE file in the repository that every mention of it links to. */
export const licence = { name: 'Apache 2.0', spdx: 'Apache-2.0', href: `${product.repo}/blob/main/LICENSE` };

/** The {licence} slot of the messages that name the licence (faq.free.a, about.licence.d, closing.terms): a link to the
 *  LICENSE file. Those messages are rendered with `markup`. */
export const licenceSlot = { licence: `<a href="${licence.href}">${licence.name}</a>` };

/** The releases page (every version, its notes and checksums). */
export const releasesHref = `${product.repo}/releases`;

/** The Sparkle update feed. pages.yml copies it from the Latest release into the deployed site; the build never makes
 *  it, so nothing links to it as a page (README, "Publishing a release"). */
export const appcastHref = `${product.site}/appcast.xml`;

/** Replacement values for {app}, {macos} and the other product slots. */
export const productVars = { app: product.name, macos: product.macos, tap: product.tap, group: product.group, bundle: product.bundle, version: product.version };

/** Substitutes the product slots in a text and leaves any other {slot} untouched for the caller. */
export function fillProduct(text) {
  return text.replace(/\{(app|macos|tap|group|bundle|version)\}/g, (_, key) => productVars[key]);
}
