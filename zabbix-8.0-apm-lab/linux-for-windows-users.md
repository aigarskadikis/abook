# Linux for Windows users

[Start](README.md)

You can follow the guide without this page. It explains what you are typing.

| In Windows | In Ubuntu |
|---|---|
| `C:\Users\you` or `%USERPROFILE%` | `/home/you`, short form `~` |
| `C:\Temp\file.txt` | `/mnt/c/Temp/file.txt` |
| `dir` | `ls`, with details: `ls -l` |
| `cd folder`, `cd ..` | the same |
| `type file.txt` | `cat file.txt` |
| `copy`, `move`, `del` | `cp`, `mv`, `rm` |
| Notepad | `nano file.txt` (save: `Ctrl+O`, `Enter`. Exit: `Ctrl+X`) |
| *Run as administrator* | `sudo` in front of the command |
| `winget install` | `sudo apt install` |
| Services (`services.msc`) | `systemctl status docker` |
| Task Manager | `top` (exit: `q`) |
| `ipconfig` | `ip address` |

## What is different

* **Upper and lower case matter.** `File.txt` and `file.txt` are two files.
* Paths use `/`, not `\`. There are no drive letters.
* **There is no Recycle Bin.** `rm` deletes at once.
* Files whose name starts with a dot, such as `.env`, are hidden. `ls -a` shows them.
* No message usually means success.
* `Ctrl+C` stops the running command. To copy text, select it and use `Ctrl+Shift+C` or a right-click.
* `Tab` completes file names, `↑` brings back earlier commands.

## How to read the blocks

| You see | Meaning |
|---|---|
| `a && b` | run `b` only if `a` worked. This is how the blocks stop at the first error |
| `a \|\| b` | run `b` only if `a` failed |
| `\` at the end of a line | the command continues on the next line, like `` ` `` in PowerShell |
| `# text` | a comment |
| `a \| b` | pass the output of `a` to `b`, as in PowerShell but as text |

## Move files between the two

* File Explorer → *Linux* → *Ubuntu-26.04* → *home* → your user name.
* From Ubuntu, `explorer.exe .` opens the current folder in File Explorer.
* Editing with a Windows editor is fine if it keeps Linux line endings (LF). VS Code and the current Notepad do.
