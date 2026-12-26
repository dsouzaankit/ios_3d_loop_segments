# Finds the quest_tools repo (generic Quest headset helpers: adb, headset discovery, proximity sensor,
# Wi-Fi, Quest Browser DevTools, SKYBOX database), which the scripts in this folder load. Dot-source
# it; sets $script:QuestToolsRepo ($null when not found) and $env:QUEST_TOOLS_REPO for child
# processes, so every helper uses the same checkout (they share %TEMP% state and one adb server).
#
# Order: $env:QUEST_TOOLS_REPO, then as in lib\SiblingRepoPath.ps1.

. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\SiblingRepoPath.ps1')
$script:QuestToolsRepo = Find-LoopSegmentsSibling -Name 'quest_tools' -EnvVar 'QUEST_TOOLS_REPO' -Marker 'QuestTools.ps1'
if ($script:QuestToolsRepo) { $env:QUEST_TOOLS_REPO = $script:QuestToolsRepo }
