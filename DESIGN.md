# CastAhead - look and layout rules

The window is an Operate surface: a player opens it, finds one option or one hit, and leaves. In a fight only the icons, the centre call and the voice speak. This file describes the UI as it is; change it when a correction changes the look.

## Source of truth

Colors, borders, buttons, lists, sliders and scroll bars come from the LibVelvet-1.0 copy in `Libs/`. `CastAheadWindow.THEME` names the tokens. No Blizzard drop-down or scroll template is used. The colors of a call come from its entry in `CastAheadMatch.ADVICE` and mean the same everywhere: icon border, centre line, name on the Sounds page.

## Window

- 1200x640 by default, 580x420 at the smallest. Every page must work at both: text wraps, tables scroll sideways, a picture box leaves when there is no room for it.
- The menu on the left has four groups: Settings, Dungeon, Raid (only while raid is on), Feedback. One page answers one question. Two pages that show the same rows become one.
- The place is picked once, on top, and holds for all pages of its group.
- When there is more than one season, a row of season buttons stands above the dungeon buttons and above the raid difficulties, with a line under it. The window opens on the season the game runs now. A season built on test data says "(draft)" in its button.
- "Made in Ukraine" stands in the bottom left corner, under the menu. The footer text beside it says whose list is shown. The only primary button is "Test drive all".
- Page names in saved settings live on in `MOVED` when a page is renamed or merged.

## Settings pages

- A group is one question ("What to call out", "Nameplate icons"). The switch stands first, its grey note under it, a live picture of the result beside it when the window is wide enough. The picture is drawn by the code that draws the real thing.
- A switch that turns a feature on is the title of its group. While it is off the rest is dimmed and still editable, so a player can prepare it. Its Test button is disabled then, because the sample needs the switch. A Test button that plays while its switch is off, such as Sound on General, stays bright.
- A setting has one home. Another page may show its state in one line with a button that names the page ("Open Sounds"), never a second control.
- Limits and "Experimental" notes stand at the bottom of their page.
- Sounds is one rule and its exceptions. Only calls that differ have a row. A sound that is gone says what plays instead.

## Guide

One table for a dungeon and for a raid: Hit, Press, When, Health. A second grey line appears only when it changes what the player does. Who hears the hit and the lead time stand in the tooltip. Checked debuffs without a call stay behind a button.

## On screen

- The centre call has at most three lines. A kick or a stun is never pushed out by a defensive call.
- Red means danger or an error, gold means a title or the current choice, grey means a note. Color never carries a fact alone.
- Nothing on screen is dragged: size and position are numbers in "Size and position", with samples that follow.

## Words

Short and plain, what the player sees or presses. "Defensive" is the word for the whole feature. No internal names and no names of other tools.
