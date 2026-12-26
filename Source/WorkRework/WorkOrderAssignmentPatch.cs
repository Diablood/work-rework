using System;
using System.Collections.Generic;
using System.Reflection.Emit;
using HarmonyLib;
using RimWorld;
using Verse;

namespace WorkRework;

// The vanilla menu checks a category summary; a detached or overridden task must
// instead use the same effective assignment as the automatic work planner.
internal static class WorkOrderAssignment
{
    internal static int Priority(Pawn_WorkSettings settings, WorkTypeDef type, Pawn pawn, WorkGiverDef giver)
    {
        if (!pawn.RaceProps.Humanlike || WorkPriorityComponent.Current is not { } component ||
            !component.HasOrganization && !component.HasOverrides(pawn))
            return settings.GetPriority(type);
        if (!settings.EverWork || pawn.WorkTypeIsDisabled(type)) return 0;
        return WorkPriorities.Effective(pawn, giver);
    }
}

[HarmonyPatch(typeof(FloatMenuOptionProvider_WorkGivers), "GetWorkGiverOption")]
internal static class WorkOrderAssignmentPatch
{
    private static IEnumerable<CodeInstruction> Transpiler(IEnumerable<CodeInstruction> instructions)
    {
        var originalPriority = AccessTools.Method(typeof(Pawn_WorkSettings), nameof(Pawn_WorkSettings.GetPriority));
        var taskPriority = AccessTools.Method(typeof(WorkOrderAssignment), nameof(WorkOrderAssignment.Priority));
        var result = new List<CodeInstruction>();
        int replaced = 0;
        foreach (var original in instructions)
        {
            var instruction = new CodeInstruction(original);
            if (instruction.Calls(originalPriority))
            {
                // Existing stack: settings, workType. Instance arguments 1/2:
                // pawn, workGiver. Leave every other native eligibility check intact.
                var pawn = new CodeInstruction(OpCodes.Ldarg_1);
                pawn.labels.AddRange(instruction.labels);
                pawn.blocks.AddRange(instruction.blocks);
                result.Add(pawn);
                result.Add(new CodeInstruction(OpCodes.Ldarg_2));
                result.Add(new CodeInstruction(OpCodes.Call, taskPriority));
                replaced++;
            }
            else result.Add(instruction);
        }
        if (replaced != 1)
            throw new InvalidOperationException($"[Work Rework] Work-order assignment patch expected one category check, found {replaced}. Game API changed.");
        return result;
    }
}
