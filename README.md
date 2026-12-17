# Run DeepSeek V4.1 Flash 1214 uncensored locally on Windows

DeepSeek V4.1 Flash 1214 uncensored runs locally on one NVIDIA GPU through [Strata](https://strata.atomgit.com/DEEPSEEK41.html). This repo is a Windows launcher for that server: `Strata.bat` opens a menu, writes the launch file, starts the model on port 8081, and saves chats when you quit. The weights are not included. Download the Q2_K-Fast GGUF from Hugging Face and point the menu at it.

The build used here is the Q2_K-Fast quant, GSQ-RCO. The Engram table is IQ4_NL and is the third shard of that set. The local API is OpenAI-compatible at `http://127.0.0.1:8081/v1/chat/completions` and the model id is `deepseek-v4.1-flash`.

## What you need

| | |
| --- | --- |
| GPU | One NVIDIA card. Strata's published floor for this model is 12 GB. The launcher was written on a 16 GB RTX 5070 Ti |
| RAM | Enough to hold the experts if you want them in memory. Q2_K-Fast copies about 180 GB of experts. This PC has 256 GB, so the menu's `auto` setting copies them. With less RAM, `auto` leaves them on the SSD |
| Disk | About 304 GB on an NVMe for the seven Q2_K-Fast shards. The Engram table is inside that set, about 111 GB. The picture file is another 0.9 GB. The DSpark drafter is another 8.5 GB and is not in this launch. A hard drive or a USB disk makes every token wait on the Engram lookup |
| OS | Windows. Strata's DeepSeek engine is installed first. The launcher starts `python -m serve.server` from `%LOCALAPPDATA%\Strata\terminal\current` |
| Runtime | Strata's `strata-dsv41` engine. This menu does not start llama.cpp |

Stock GGUFs also load in llama.cpp b11870 or newer. That is a different runtime. The files and the start command below are for Strata.

## Which files to download

Download these two pieces. Do not look for them in this repo.

| File | Size | What it is |
| --- | --- | --- |
| `DeepSeek-V4.1-Flash-1214-GSQ-RCO-Q2_K-Fast-00001-of-00007.gguf` through `00007` | 304 GB | Uncensored Q2_K-Fast set, seven shards. Shard 3 is the IQ4_NL Engram table |
| `mmproj-DeepSeek-V4.1-Flash-1214-BF16.gguf` | 0.9 GB | Picture file. Put it in the parent of the shard folder |
| `DeepSeek-V4.1-Flash-1214-DSpark.gguf` | 8.5 GB | DSpark drafter. Not in this launch. The engine leaves it unloaded |

- Weights and the picture file: [AtomicChat/DeepSeek-V4.1-Flash-1214-Uncensored-GSQ-RCO-GGUF](https://huggingface.co/AtomicChat/DeepSeek-V4.1-Flash-1214-Uncensored-GSQ-RCO-GGUF)
- How Strata places the model: [DeepSeek-V4.1-Flash](https://strata.atomgit.com/DEEPSEEK41.html)

```bash
hf download AtomicChat/DeepSeek-V4.1-Flash-1214-Uncensored-GSQ-RCO-GGUF --include "DeepSeek-V4.1-Flash-1214-GSQ-RCO-Q2_K-Fast-*-of-00007.gguf" --local-dir ds-1214-q2k-fast
hf download AtomicChat/DeepSeek-V4.1-Flash-1214-Uncensored-GSQ-RCO-GGUF --include "mmproj-DeepSeek-V4.1-Flash-1214-BF16.gguf" --local-dir .
```

This launcher's menu row is the uncensored Q2_K-Fast pack. That row is option 1. Option 2 is the desktop app, and it is not recommended.

## Option 1. Terminal (recommended)

`Strata.bat` is the way to run this pack. It writes `%LOCALAPPDATA%\Strata\launch\ist-das-2-25bpw-256k.json` and starts `python -m serve.server` from `%LOCALAPPDATA%\Strata\terminal\current`. The server listens on `0.0.0.0:8081`. The model id is `deepseek-v4.1-flash`. Saved chats are `slot-*.bin` in `launch\ds4-slots`.

```text
%LOCALAPPDATA%\Strata\terminal\current\          junction to terminal\0.1.59
  strata.py
  serve\
  python\
  engine-dsv41\
%LOCALAPPDATA%\Strata\launch\
  ist-das-2-25bpw-256k.json
  ds4-slots\
  ds-pictures\
<data>\
  mmproj-DeepSeek-V4.1-Flash-1214-BF16.gguf
  ds-1214-q2k-fast\
    DeepSeek-V4.1-Flash-1214-GSQ-RCO-Q2_K-Fast-00001-of-00007.gguf
    DeepSeek-V4.1-Flash-1214-GSQ-RCO-Q2_K-Fast-00002-of-00007.gguf
    DeepSeek-V4.1-Flash-1214-GSQ-RCO-Q2_K-Fast-00003-of-00007.gguf
    DeepSeek-V4.1-Flash-1214-GSQ-RCO-Q2_K-Fast-00004-of-00007.gguf
    DeepSeek-V4.1-Flash-1214-GSQ-RCO-Q2_K-Fast-00005-of-00007.gguf
    DeepSeek-V4.1-Flash-1214-GSQ-RCO-Q2_K-Fast-00006-of-00007.gguf
    DeepSeek-V4.1-Flash-1214-GSQ-RCO-Q2_K-Fast-00007-of-00007.gguf
    maya-ds4\
```

`maya-ds4` is the pack folder the launch file's `--pack` path names. Strata writes that folder name. The server is still `strata-dsv41`.

The launch file's `--pack` path is the prepared pack. A folder of the same weight files from an earlier download still works when that path names it. The menu does not read the GUI settings file.

## Option 2. Desktop GUI (not recommended)

Use the desktop app only if you want the Strata window. The terminal in option 1 is the supported launch. The app that still starts DeepSeek is Strata 0.2.13. The current public installer is 0.2.28, and 0.2.14 and newer do not start this model. Install 0.2.13 and do not press Update Strata.

[Strata-0.2.13-windows-x64-setup.exe](https://github.com/Niko1221/Strata/releases/download/v0.2.13/Strata-0.2.13-windows-x64-setup.exe) is 113,296,921 bytes. Strata is MIT.

`gui/strata-deepseek-v4.1-flash-ist-das-2.25bpw.json` is the old 1017 desktop template. It is not the pack option 1 starts. It has the download links for the installer, the four 1017 shards, the Engram file, the drafter, and the picture file. The app ignores the `downloads`, `id`, `label`, `note`, and `client` keys. Fill in `exe`, `--pack`, `tokenizer`, `cwd`, `log`, and `lib_dirs` for the PC, then save it as `%LOCALAPPDATA%\Strata\install\strata-deepseek-v4.1-flash-ist-das-2.25bpw.json`. Preparing the model in the app does not change the option 1 launch file.

The name the GUI server lists is `deepseek-v4.1-flash-ist-das-2.25bpw`. `deepseek41-ist-das-2.25bpw` is an alias of that same load. The desktop app answers on `http://127.0.0.1:47832/v1`. Another PC on the LAN uses this PC's LAN address and port 47832.

Stock 0.2.13 accepts reasoning effort `none`, `low`, `medium`, or `high`. This option uses `100`, which this pack's template reads as the top level. If the settings screen rejects `100`, set that one value to `high`.

```text
%LOCALAPPDATA%\Programs\Strata\
  strata-desktop.exe
%LOCALAPPDATA%\Strata\install\
  strata-deepseek-v4.1-flash-ist-das-2.25bpw.json
  engine-dsv41\0.1.59-windows-x86_64-cuda-cuda13\strata-dsv41.exe
  ds4-slots\
  ds-pictures\
<data>\
  strata-atomic-xs\
    models\deepseek-v4.1-flash-IST-DAS-2.25bpw\     junction to the weight folder
    models\deepseek-v4.1-flash-shared\
      DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf
      dspark-DeepSeek-V4.1-Flash-1017-Q8_0.gguf
      mmproj-BF16.gguf
    packs\deepseek-v4.1-flash-ist-das-2.25bpw\
      pack-source.json
      tokenizer\
      ds4.txt
      engram.bin
      expert-profile.bin
      tensors.txt
```

The four shards stay in the weight folder the junction points at. The drafter and the picture file are the shared folder. `pack-source.json` names the weight folder. The GUI listens on `0.0.0.0:47832` and on `127.0.0.1:47831`. The engine itself stays on `127.0.0.1`.

The uncensored edit and its measurements are on the [1214 card](https://huggingface.co/AtomicChat/DeepSeek-V4.1-Flash-1214-Uncensored-GSQ-RCO-GGUF).

## How to start it

1. Install Strata and let it download the DeepSeek engine for your GPU.
2. Put the seven Q2_K-Fast shards and the picture file where option 1 can see them. See "Option 1. Terminal".
3. Double-click `Strata.bat`.
4. Choose `1` for Q2_K-Fast, then `S` to start.

The server listens on `0.0.0.0:8081`. From this PC the base URL is `http://127.0.0.1:8081/v1`. Chat completions are `http://127.0.0.1:8081/v1/chat/completions`. The key is the `api_key` already in your launch JSON. It is not published here.

A client that sends its own temperature or reasoning effort overrides the menu. This pack's template accepts `low` (50), `high` (75), and `max` (100), or a whole number from 1 to 100. This copy's saved default is `max`.

## VS Code

On this PC, VS Code calls the server itself, so `127.0.0.1` works. Put this in `%APPDATA%\Code\User\chatLanguageModels.json`. Replace the secret with the input VS Code already stored for your API key. Do not paste the key in as plain text. A literal key in this file is sent as an empty Bearer token.

The Copilot block sets the thinking level. Its path has to match the provider `name` above it. This example uses `Local`.

```json
[
	{
		"name": "Local",
		"vendor": "customendpoint",
		"apiKey": "${input:chat.lm.secret.YOUR_SECRET}",
		"apiType": "chat-completions",
		"models": [
			{
				"id": "deepseek-v4.1-flash",
				"name": "DeepSeek V4.1 Flash",
				"url": "http://127.0.0.1:8081/v1/chat/completions",
				"toolCalling": true,
				"vision": true,
				"maxInputTokens": 917504,
				"maxOutputTokens": 131072,
				"thinking": true,
				"supportsReasoningEffort": [
					"low",
					"high",
					"max"
				],
				"reasoningEffortFormat": "chat-completions"
			}
		]
	},
	{
		"name": "Copilot",
		"vendor": "agent-host-copilotcli",
		"settings": {
			"customendpoint/Local/deepseek-v4.1-flash": {
				"thinkingLevel": "max"
			}
		}
	}
]
```

`thinkingLevel` is `max`. This pack reads `low`, `high`, and `max`.

The URL includes `/chat/completions`. That is what VS Code wants. Cursor does not.

## Cursor

Cursor does not call `127.0.0.1` on your PC. Its own servers build the prompt and then call the base URL, so localhost is their machine, not yours. Put a public HTTPS address in front of port 8081. Open **Cursor Settings → Models**. The screen should look like this:

| Setting | Value |
| --- | --- |
| Custom model | `deepseek-v4.1-flash`, toggle on |
| API Key | The same key as `api_key` in the launch JSON |
| Use OpenAI API Key | On. Cursor shows **Secret saved** |
| Override OpenAI Base URL | On |
| Base URL | `https://myllm.com/v1/` |

`https://myllm.com/v1/` is the shape, not a real host. Use the public name that forwards to this PC, and stop at `/v1/`. If the box contains `/chat/completions`, Cursor asks for a path the server answers 404 to.

Add the model with **+ Add Custom Model**, then turn its switch on. Start a new chat and pick `deepseek-v4.1-flash`, not Cursor's own DeepSeek entry, and not Grok, Composer, or Auto. Those names are looked up on Cursor's servers. With the override on, that lookup returns "We're having trouble finding the resource you requested."

The override applies to every OpenAI-style model in that Cursor profile. Turn **Use OpenAI API Key** off when you want Cursor's own models. The saved key and base URL stay put. `Ctrl+Shift+0` toggles them. Tab, Auto, and Cloud Agents do not use this override.

## The menu

The first screen lists the model and the split it will use: RAM, SSD, and VRAM left after the reserve.

| Key | What it does |
| --- | --- |
| Model number | Open settings for that pack |
| S | Save the settings and start the server |
| B | Back to the model list |
| Stop | End the server immediately. Chats in memory are not written |
| Stored conversations | Show saved chats: time, size, token count, slot, quant |
| Delete stored conversations | Delete those files after you type `YES` |
| Q on the model list | Close the menu |
| Q on the stats screen | Save chats, then unload |

While the model is up, the window tails the engine log and prints a line every 5 seconds: state, tokens per second, GPU use, GPU memory, and free RAM.

Q on the stats screen asks the server to unload. The server writes the conversation slots, stays loaded for 5 seconds after that save starts, then exits. The launcher waits until the log shows the write. It then closes the server and runs `clear-standby.ps1`, which needs an administrator prompt. If there is nothing to save, because the model is not loaded or no chat was written, Q still closes the server. If a save was started and the slot files were not written while the engine is still running, the model is left loaded. Stop on the main menu does not save and does not clear standby.

## Clear standby

`clear-standby.bat` and `clear-standby.ps1` are a separate tool. They sit next to `Strata.bat`. Double-click the bat. It runs the script beside it, asks Windows for administrator approval, and clears the standby list: RAM Windows is holding as cache. It does not start Strata, unload the model, or delete chats. Cancelling the prompt leaves the standby list as it is. Press Enter to close the window.

Saved chats are `slot-*.bin` files in `%LOCALAPPDATA%\Strata\launch\ds4-slots`. A chat still inside the running server does not appear there until a save.

## Option 1 defaults

These are the settings option 1 starts with. In the menu each one is the first choice and is marked **The default**. A request that sends its own sampling or effort still overrides that request. Option 2, the desktop GUI, is not recommended. It uses these same engine numbers when its settings file is the one in `gui/`.

| Setting | Default |
| --- | --- |
| VRAM reserve | 1800 MiB |
| CPU threads | 20 |
| Experts per word | 5 |
| Context | 1,048,576 tokens |
| Experts in RAM | auto |
| Vision | on, tower in RAM, loaded on the first picture |
| DSpark | auto, which leaves it unloaded on this PC. Confidence 0.65 |
| Parallel requests | 1. The `--parallel` flag is left out |
| Long prompts | off |
| Prompt chunk | 4096 |
| Expert cache | off |
| Conversation folder | 16 GB |
| Chats in RAM | 2 |
| Temperature, top p, min p | 1.0, 1.0, 0 |
| Top k, frequency penalty, presence penalty | off, 0, 0 |
| Repetition penalty, seed | 1, auto |
| Reasoning effort | max (100) |
| Thinking budget | 32,768 tokens |
| Output tokens | 131,072 |
| Arena pin | on |
| Unload when idle | off |

## Settings worth setting

The menu writes the launch JSON, including every copy of the argument list. `auto` removes that flag and leaves the engine default. A running server keeps the flags it was started with. The next start picks up a change.

For a local DeepSeek V4.1 Flash box, these are the ones that change fit and speed:

- **Experts in RAM.** `auto` copies them into RAM when they fit beside about 9 GB free, and leaves them on the SSD when they do not. `yes` forces the copy and, on this engine, skips saving conversations. Leave it on `auto`.
- **VRAM reserve.** Free graphics memory for the prompt buffer. A larger reserve keeps more hot experts on the GPU. A small one builds a longer prompt chunk and a slower reply.
- **CPU threads and experts per word.** This model picks 6 experts per token. The menu can ask for fewer. Threads are the CPU cores that compute the experts the GPU does not hold.
- **Vision.** On, off, kept on the GPU, or loaded only when an image arrives.
- **DSpark.** The 8.5 GB drafter, `DeepSeek-V4.1-Flash-1214-DSpark.gguf`. This launch does not include that file. The saved launch has no `--dspark` flag, so the engine leaves the drafter unloaded. Confidence stays at 0.65 for when it is turned on.
- **Conversation folder and chats in RAM.** How much disk the saved chats may use.
- **Reasoning effort, thinking budget, output cap.** Used when the request does not set them. Names this pack reads are `low` (50), `high` (75), and `max` (100).
- **Idle unload.** Minutes with no request before the model unloads, or off.
- **Sampling.** Temperature, top p, min p, top k, penalties, seed, stop text.

The rest of the menu is GPU count, tensor parallel, SSD cache, expert cache, arena pin, and the prompt chunk. Same screen, same save.

## Common questions

**Can I run DeepSeek V4.1 Flash 1214 uncensored on one GPU?**  
Yes. The backbone does not have to fit in VRAM. Strata keeps a few hot experts on the GPU, computes the rest on the CPU, and reads the Engram table from the NVMe a few rows per token. One 12 GB NVIDIA card is the published floor.

**How much disk and RAM does the uncensored Q2_K-Fast pack use?**  
About 304 GB for the seven shards. The Engram table is inside that download. Copying the experts into RAM takes about 180 GB of system memory. The picture file is 0.9 GB.

**What is the local API URL?**  
`http://127.0.0.1:8081/v1/chat/completions`. Model id `deepseek-v4.1-flash`. Send the API key from your launch JSON as a Bearer token.

**Does quitting the window lose the chat?**  
Q on the stats screen saves, then unloads. Closing with Stop, or starting a second model, does not save the chat that is only in memory.

**Where are the weights?**  
[AtomicChat's uncensored Q2_K-Fast GGUF](https://huggingface.co/AtomicChat/DeepSeek-V4.1-Flash-1214-Uncensored-GSQ-RCO-GGUF). This repo is the launcher.

## Reference numbers

Measured on an i9-14900KF, 256 GB DDR5, RTX 5070 Ti. Later launches changed the reserve, thread count, vision, and reasoning effort. Read the date before quoting a speed.

- 8 Nov 2026, engine 0.1.58, thinking off: IQ2_XS read long prompts at about 900–1,200 tok/s and replied at about 12–17 tok/s.
- 24 Nov 2026, engine 0.1.59, 1,625 MiB reserve, effort `high`: cold prompt 837 tok/s, reply 21.9 tok/s over 269 requests.

Quality numbers for the quant and the uncensored edit are on the [AtomicChat card](https://huggingface.co/AtomicChat/DeepSeek-V4.1-Flash-1214-Uncensored-GSQ-RCO-GGUF) and the [Strata DeepSeek page](https://strata.atomgit.com/DEEPSEEK41.html). The speed lines above are the earlier 1017 IQ2_XS runs.
