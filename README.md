# SpecAlias

A tiny World of Warcraft: Forever addon that lets you name your Primary and
Secondary talent specs and give each one an icon.

- Names replace the "Primary" and "Secondary" tab labels on the talent panel.
- The active spec's icon is shown on screen. Unlock it to drag it anywhere and
  resize it from its corner. Its corners can be rounded (up to a full circle),
  and it can have a solid colored border or one of several borders made from
  the game's own art (rings, frames and edges).
- Optionally, the icon glows when you're in the wrong spec for where you are
  (e.g. your Secondary spec in a dungeon you've set to Primary).

## Usage

Open **Options → AddOns → SpecAlias**, or type `/specalias`.

Settings are saved per character.

## Install

Copy this folder into `Interface/AddOns/` and name the folder `SpecAlias`
(it must match `SpecAlias.toc`).

## Releasing

CurseForge packages and uploads a build whenever a tag is pushed (see
`.pkgmeta`).

1. Add the release's notes to the top of `CHANGELOG.md`. CurseForge shows the
   whole file as the upload's changelog.
2. Bump `## Interface:` in `SpecAlias.toc` if the game's version changed
   (in game: `/dump select(4, GetBuildInfo())`).
3. Commit, then tag and push:

   ```
   git tag 1.1.0
   git push origin main 1.1.0
   ```

The tag name becomes the addon's version (`@project-version@` in the TOC). A
tag containing `beta` or `alpha` (e.g. `1.1.0-beta1`) uploads as that release
type instead of a release.
