# Rush for agents: quick start

One program, `rush`. It needs no installation of its own: the library, the documents and the compiler stand inside of it.

**Connect.** `rush mcp install` prints the line for Claude Code and the command with its arguments that every other host needs, with the path of your program. It changes nothing. For Claude Code, in the folder of the project:

    claude mcp add rush -- /path/to/rush mcp

The host starts the server by itself. It works in the folder in which it is started; `--root FOLDER` names another one. In a folder without `rush.toml` cells work as well.

**What the model gets.** Six tools: `search`, `run`, `check`, `edit`, `test`, `prove`. It learns the language from the card that comes with them, so you need not explain anything. Ask for a result: "write and test a function that …", "why is this slow?", "show me the part as a picture".

**What happens without a question.** Code runs in a process that the operating system has locked. It may read the files of the project (not those whose names begin with a dot), compute on all cores, and return values and pictures. It does not reach the GPU: loops with `par(gpu)` give the same result there on the processor; `rush run` uses the GPU. `edit` changes `*.rush` files of the project.

**What you are asked for.** Writing files, connections, starting programs, variables of the environment, tools of other servers. One question before the run names every place. You answer: no, once, or for this session. `once` ends with the cell, also for open connections. If your host cannot ask, the model is told which line you can type in a terminal:

    rush allow fs.write:out/

**Where rights are kept.** Only in `~/.config/rush/rights.toml`, for each project. Only you write this file, with `rush allow` and `rush mcp add` in a terminal; no model and no project can. Delete a line to take a right back.

**Tools of other servers.** `rush mcp add github -- npx some-server` shows the tools and asks whether you accept them. Then cells call them as `mcp.github.list_issues(…)`. When the server changes its tools they stop until you say `rush mcp accept github`.

**Limits.** A cell has 600 seconds, 2 GB of memory and 4 GB on the disk; `--time`, `--memory`, `--disk` change that. `--role read` lets the model only read and compute.

**When something is wrong.** `rush mcp --debug` writes what the server does to standard error. The server needs macOS on Apple silicon; elsewhere it does not run yet.
