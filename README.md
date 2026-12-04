# Vegas Access

Accessibility for the NES game **Vegas Dream**. Hear the menus, bets, cards and story dialogue through your Windows screen reader.

## Getting started

1. [Download Vegas Access for Windows](https://github.com/jage9/vegas-access/releases/latest/download/vegas-access.zip) and extract the ZIP to a folder in Documents. You'll need 64-bit Windows 10 or 11.
2. Put your own US Vegas Dream ROM beside `Play Vegas Dream.cmd` and name it `Vegas Dream.nes`. You can also keep the ROM where it is and drag its `.nes` file onto the launcher.
3. Start your screen reader and open `Play Vegas Dream.cmd`. The first launch downloads Mesen and the Prism speech software. Setup uses an existing 64-bit Python 3.13 installation if it's compatible, or downloads its own copy. After that you can play offline.
4. Focus the **Mesen game window** and listen for “Push Start button.” You can minimize the separate Script window. Closing it stops game speech.

To update, close Mesen and extract the new ZIP into the same folder to keep your saves and controller settings. If your ROM is already named `Vegas_dreams.nes`, you can keep that name.

## Play

Wait at the title to hear the opening sequence, or press **W** to start. Use the arrows and **S** to choose **Vegas Dream** for the story or **One Spot** for casino play. In story mode, choose **Start** for a new game. Press **?** for the reader's help on the current screen.

The player list starts on **End**. Press Up twice to find **Name Entry**, then S. Choose a player slot and Mr. or Ms. Use the arrows and S to enter your name. Choose **End** on the letter grid, then **End** on the player list. Use Left or Right to pick a game and **W** to enter it.

When you set a blackjack, roulette or Keno bet, Left and Right choose the dollar column. Up and Down change the amount. You'll hear the new bet and how much cash you have left. In blackjack, the reader calls each card as it lands. When it's your turn, use Up or Down to hear the choices and S to act.

**Q** opens the casino menu during play. Choose **Game Change** to switch tables or **Return** to keep playing. In story mode, **Game Stop** gives you a password. Write it down and choose **Continue** the next time you play.

## Keyboard controls

When the game asks you to press A, it means NES A. On the default keyboard layout, press **S**.

| Keyboard | NES control |
| --- | --- |
| Arrow keys | Direction pad |
| S | A, usually confirm |
| A | B, often go back |
| W | Start |
| Q | Select |

## Help and reader shortcuts

| Key | What you'll hear |
| --- | --- |
| Question Mark | Help for the current screen |
| R | The last announcement, or your entry so far on a name or password grid |
| T | Details on the current screen, such as the visible table, reel rows or Keno tickets |
| B | Your bankroll. “Last shown” means the last amount the game displayed. |
| H | Your blackjack cards, plus the total when the game shows it |
| D | The dealer's visible cards |

## Mesen settings and controllers

With the Mesen game window focused, tap and release **Left Alt** by itself. When you hear **File**, press Right Arrow twice, past **Game** to **Settings**. Press Down Arrow to open the menu. Your screen reader handles these menus and dialogs.

For a controller, choose **NES** and press Enter. Go to the **Input** tab and choose **Setup** beside Port 1 or Port 2. Up to four registered players can take turns sharing a controller.

## If the game is silent

If you hear “Script,” use Alt+Tab to switch to the game window and press **R**. If you opened the ROM directly in Mesen or closed the Script window, save your game, close Mesen and reopen `Play Vegas Dream.cmd`.

If setup stops, the launcher leaves the error message on screen. If you report a problem during play, include what you pressed and what you heard. The launcher records startup and speech errors in `%LOCALAPPDATA%\Vegas Dream Reader\launcher.log`.

## Working on the mod

`reader.lua` loads the screen readers in the `reader` folder. The Windows launcher in `play.py` sends their announcements to Prism. [How we made Vegas Dream speak](docs/how-we-made-vegas-dream-speak.html) explains how the reader recognizes a screen and decides when to speak.

From a source checkout, run the following commands in PowerShell to set up the launcher tests and build `dist\vegas-access.zip`.

```powershell
py -3.13-64 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m unittest discover -s tests
.\.venv\Scripts\python.exe tools\package_release.py
```
