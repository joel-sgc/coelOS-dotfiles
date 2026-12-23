# One shared instruction file for every AI agent on the machine. Claude Code
# imports it from ~/.claude/CLAUDE.md (`@~/.nixos/home/agents/global.md`), which
# also holds the RTK import and isn't managed here.
{ ... }:
{
  home.file = {
    ".codex/AGENTS.md".source = ./agents/global.md;
    ".gemini/GEMINI.md".source = ./agents/global.md;
  };
}
