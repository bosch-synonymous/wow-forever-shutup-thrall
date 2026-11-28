# Shut Up, Thrall

Version 0.1.7 for WoW Forever.

**Shut Up, Thrall** tones down Warchief's Blessing's thunder and hides its blessing announcements from Thrall and the Herald of Thrall in chat.

Designed for **WoW Forever**. No additional addons are required.

## We get it. Blackhand sucked.

Settle down, thrall. We heard you the first thousand times. Some people find thunderbolts and lightning very, very frightning, dontchano.

Happy to accept the blessing, but I don't want to hear about it.

The downside is anything else that uses that thunder sound will also be silenced.

Did I say "downside"? How silly of me.

## The lightning round continues

For the life of me, I can't figure out how to get rid of it.

## Getting started

1. Close WoW.
2. Extract the package's `ShutUpThrall` folder into your Forever client's `Interface/AddOns` folder.
3. Check that `Interface/AddOns/ShutUpThrall/ShutUpThrall.toc` exists, without an extra nested folder.
4. Restart the client and enable **Shut Up, Thrall**.
5. Type `/st` or `/shutupthrall` to see the mute settings; `/st help` lists commands.

Settings are shared across all of your characters. When updating, replace the addon folder; your saved settings are retained.

## Commands

| Command | Action |
| --- | --- |
| `/st status` | Show the current options. |
| `/st mute` | Mute the sound and shout, for added peace and quiet. |
| `/st unmute` | Unmute the sound and shout, for the sake of masochism. |
| `/st chat mute` / `/st chat unmute` | Mute or unmute the blessing shouts. |
| `/st sound mute` / `/st sound unmute` | Mute or unmute the thunder. |

## Compatibility & issue reporting

Thrall's other dialogue stays visible.

Announcement matching has an English fallback. Other locales have limited coverage. Speech bubbles, text-to-speech narration and separate dialogue displays should still work.

This addon probably won't play nice with other addons that do the same thing: our settings won't necessarily be theirs.

Please report issues in the project comments with your addon version, other installed addons and their versions, client build, where it happened, your chat/sound options, steps to reproduce and any error text.

By **Synonymous_Bosch** · [MIT License](LICENSE).

[Player guide](src/ShutUpThrall/README.md) · [Changelog](CHANGELOG.md)
