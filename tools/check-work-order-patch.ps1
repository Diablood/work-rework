[CmdletBinding()]
param(
    [string]$RimWorldDir = 'D:\SteamLibrary\steamapps\common\RimWorld',
    [string]$HarmonyAssemblyPath = 'D:\SteamLibrary\steamapps\workshop\content\294100\2009463077\1.7\Assemblies\0Harmony.dll'
)
$ErrorActionPreference = 'Stop'
if (-not ('OrderPatchContext' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.Loader;
public sealed class OrderPatchContext : AssemblyLoadContext {
    private readonly string gameDirectory;
    public OrderPatchContext(string gameDirectory) : base(false) { this.gameDirectory = gameDirectory; }
    protected override Assembly Load(AssemblyName name) {
        if (name.Name.StartsWith("System.") || name.Name == "mscorlib" || name.Name == "netstandard") return null;
        string path = Path.Combine(gameDirectory, name.Name + ".dll");
        return File.Exists(path) ? LoadFromAssemblyPath(path) : null;
    }
}
'@
}
$loader = [OrderPatchContext]::new($RimWorldDir)
$harmony = $loader.LoadFromAssemblyPath($HarmonyAssemblyPath)
$game = $loader.LoadFromAssemblyPath((Join-Path $RimWorldDir 'Assembly-CSharp.dll'))
$projectRoot = Split-Path -Parent $PSScriptRoot
$mod = $loader.LoadFromAssemblyPath((Join-Path $projectRoot '1.7\Assemblies\WorkRework.dll'))
$flags = [Reflection.BindingFlags]'Public,NonPublic,Static,Instance'
$target = $game.GetType('RimWorld.FloatMenuOptionProvider_WorkGivers', $true).GetMethod('GetWorkGiverOption', $flags)
$processor = $harmony.GetType('HarmonyLib.PatchProcessor', $true)
$reader = @($processor.GetMethods() | Where-Object Name -eq 'GetOriginalInstructions' | Where-Object { $_.GetParameters().Length -eq 2 })[0]
if ($null -eq $reader) { throw 'Harmony instruction reader unavailable.' }
$body = $reader.Invoke($null, @($target, $null))
$transpiler = $mod.GetType('WorkRework.WorkOrderAssignmentPatch', $true).GetMethod('Transpiler', $flags)
$arguments = [object[]]::new(1)
$arguments[0] = $body
$transformed = @($transpiler.Invoke($null, $arguments))
$originalMethod = $game.GetType('RimWorld.Pawn_WorkSettings', $true).GetMethod('GetPriority', $flags)
$helper = $mod.GetType('WorkRework.WorkOrderAssignment', $true).GetMethod('Priority', $flags)
$checks = 0
function Check([bool]$value, [string]$message) { if (-not $value) { throw $message }; $script:checks++ }
Check ($transformed.Count -eq $body.Count + 2) 'Expected exactly two argument loads added.'
Check (@($transformed | Where-Object { $_.operand -eq $originalMethod }).Count -eq 0) 'Category priority check remains in menu.'
Check (@($transformed | Where-Object { $_.operand -eq $helper }).Count -eq 1) 'Expected one task-specific priority check.'
$index = 0
foreach ($instruction in $body) {
    if ($instruction.operand -eq $originalMethod) {
        Check ($transformed[$index].opcode -eq [Reflection.Emit.OpCodes]::Ldarg_1) 'Pawn argument not passed.'
        Check ($transformed[$index + 1].opcode -eq [Reflection.Emit.OpCodes]::Ldarg_2) 'WorkGiver argument not passed.'
        $index += 3
    } else {
        if ($instruction.opcode -ne $transformed[$index].opcode -or -not [object]::Equals($instruction.operand, $transformed[$index].operand)) {
            throw 'An unrelated native instruction was changed.'
        }
        $index++
    }
}
Check ($index -eq $transformed.Count) 'Unrelated native instruction sequence changed.'
Write-Output "$checks work-order transpiler checks passed on installed game IL. No GUI or executable launched."
