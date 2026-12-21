/// <reference types="astro/client" />
declare namespace App {
  interface Locals {
    /** Message lookup for the page language; each route assigns it before rendering any component. */
    wording: import('./i18n/t').Wording;
  }
}
