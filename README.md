> **⚠️ A word of shame from the author**
>
> Most of this book was written by a machine that talks back, and I'm not
> proud of it.
>
> That's the deal with the talking machine. It feels great: every problem
> solved in seconds, a little dopamine snack every time. But every problem it
> solves is one I didn't solve, and the skills I don't use wander off without
> saying goodbye. Powerless, dependent, and very well assisted.
>
> A brain is a muscle. Skip leg day for a year and the stairs start to look
> personal. Skip thinking for a year and every small problem starts to look
> like a job for somebody else. The machine is a very comfortable sofa, and
> I've been sitting on it a lot.
>
> Offline, problems don't come with a search box. The neighbour's fence
> leans, the car makes a new noise, a friend goes quiet for a month. No prompt
> fixes any of that. It takes hands, patience, and the old-fashioned courage
> to knock on a door and talk to a human face to face. We're getting worse at
> all three. We can spin up a server in a minute, but freeze when the power
> goes out and the router lights go dark.
>
> So use these tools if they help. But please, go straighten that fence yourself.

# abook
A tool book by Aigars Kadikis

## Contents

| Project | What it does | Runs on |
|---|---|---|
| [pptx2pdf](pptx2pdf/README.md) | Converts a folder of PowerPoint presentations to PDF, with folder pickers, a progress bar and a colour-coded log | Windows, PowerShell 7, Microsoft PowerPoint |
| [wsl](wsl/README.md) | WSL2 Image Manager: downloads official Linux images (AlmaLinux, Rocky Linux, Ubuntu, Fedora, Debian), keeps them offline and turns them into ready-to-use WSL2 machines with one click | Windows 10 / 11, PowerShell 7 |
| [sony-playstation-sender-zabbix-trapper](sony-playstation-sender-zabbix-trapper/README.md) | Turns the face buttons of official Sony PS1, PS2, PS3 and PS4 controllers (not third-party look-alikes) into two on/off switches for Zabbix trapper items, with all controllers working at the same time | Linux, Python 3, `zabbix_sender` |
| [autoBackup2external](autoBackup2external/README.md) | Plug in an external USB hard drive and the folders mapped to it in a CSV file are synced with rsync. The drive is then unmounted and powered off ("Safely Remove"), ready to unplug. Comes in a bash version and a Python version | Debian 13 Linux, udev, systemd, rsync, udisks2 |
| [subtitle-tools](subtitle-tools/README.md) | Creates an `.srt` subtitle file next to an MKV video with local Whisper speech recognition on the CPU. Audio is never uploaded, and places where words may be missing are flagged for review | Debian 13 Linux, Python 3, FFmpeg, faster-whisper |
| [zabbix-8.0-apm-lab](zabbix-8.0-apm-lab/README.md) | Step-by-step guide to a complete Zabbix 8.0 monitoring lab in Docker, with PostgreSQL/TimescaleDB, ClickHouse and Envoy. It watches itself from the start: web requests and slow database queries show up in the *APM* menu. No Linux experience needed | Windows 10 / 11, WSL2 (Ubuntu), Docker, 16 GB RAM |
