; Copyright (C) 2026 Awrawra
; SPDX-License-Identifier: GPL-3.0-only
; This file is part of Honest Work - Workers of Skyrim, free software under the
; GNU General Public License, version 3. See the LICENSE file at the repository root.

ScriptName WOSK_PaleDelivery Hidden

; Only new estate deliveries opt in. Legacy saves keep their old pickup path.
Bool Function ProtectedBatch(Actor akWorker) global
    return akWorker && StorageUtil.GetIntValue(akWorker, "WOSK_PaleDeliveryV2", 0) == 1
EndFunction

Function Prepare(Actor akWorker, ObjectReference akChest) global
    StorageUtil.SetFormValue(akWorker, "WOSK_PaleDelivery", akChest)
    Int i = 0
    while i < 4
        StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleDone_" + i)
        StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleIntent_" + i)
        StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleBefore_" + i)
        i += 1
    endwhile
    StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleDeliveryTries")
    StorageUtil.SetIntValue(akWorker, "WOSK_PaleDeliveryLock", 1)
    StorageUtil.SetIntValue(akWorker, "WOSK_PaleDeliveryV2", 1)
EndFunction

Bool Function Deliver(Actor akWorker) global
    if !ProtectedBatch(akWorker)
        return false
    endIf
    ; Pluck claims the permit before inventory calls. UI, timeout and dismissal
    ; share it; a second stack cannot mint the same batch while one is running.
    if StorageUtil.PluckIntValue(akWorker, "WOSK_PaleDeliveryLock", 0) != 1
        return false
    endIf
    Bool delivered = DeliverClaimed(akWorker)
    StorageUtil.SetIntValue(akWorker, "WOSK_PaleDeliveryLock", 1)
    return delivered
EndFunction

; TODO-VERIFY: 00300E, 00300F, 003035, 003011, 003012 (HearthFires.esm) - building material items read offline; not yet confirmed in game.
Int Function ItemId(string asTaskId, Int aiIndex) global
    if asTaskId == "labor_sawlog"
        if aiIndex == 0
            return 0x00300E
        endIf
        return 0
    endIf
    if aiIndex == 0
        return 0x00300F
    elseIf aiIndex == 1
        return 0x003035
    elseIf aiIndex == 2
        return 0x003011
    elseIf aiIndex == 3
        return 0x003012
    endIf
    return 0
EndFunction

Int[] Function Counts(string asTaskId, Int aiQty) global
    Int[] counts = new Int[4]
    if asTaskId == "labor_sawlog"
        counts[0] = aiQty
    elseIf asTaskId == "labor_building_materials" && aiQty >= 7
        counts = WOSK_WorkerAliasScript.BuildingMaterialCounts(aiQty)
    endIf
    return counts
EndFunction

; An intent records the target count read just before its AddItem. It is
; reconciled when the target holds at least the batch above that count. A
; failed readback keeps the intent, so a late inventory update is still
; recognised; the next attempt that still finds it short drops it (abDropStale)
; and starts over from the count it reads then, never from the old one.
; ASSUMPTION: the target count is not lowered between an AddItem and its
; reconciliation (the player emptying the chest in that window would let the
; next attempt add the part again); not measured in game (TESTPLAN F40.2B.2).
Bool Function Reconciled(Actor akWorker, ObjectReference akTarget, Form akItem, Int i, Int aiCount, Bool abDropStale) global
    if StorageUtil.GetIntValue(akWorker, "WOSK_PaleIntent_" + i, 0) != 1
        return false
    endIf
    Int before = StorageUtil.GetIntValue(akWorker, "WOSK_PaleBefore_" + i, 0)
    if akTarget.GetItemCount(akItem) - before >= aiCount
        return true
    endIf
    if abDropStale
        StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleIntent_" + i)
        StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleBefore_" + i)
    endIf
    return false
EndFunction

Bool Function DeliverClaimed(Actor akWorker) global
    Int qty = StorageUtil.GetIntValue(akWorker, "WOSK_PendingDeliveryQty", 0)
    ObjectReference target = StorageUtil.GetFormValue(akWorker, "WOSK_PaleDelivery", None) as ObjectReference
    if qty <= 0
        return false
    endIf
    string taskId = StorageUtil.GetStringValue(akWorker, "WOSK_TaskId", "")
    Int used = 4
    if taskId == "labor_sawlog"
        ; Preserve the vanilla construction credit, including batches issued
        ; by the previous receipt path. Never also add logs to the chest.
        if target != Game.GetPlayer() && (StorageUtil.GetIntValue(akWorker, "WOSK_PaleIntent_0", 0) == 1 || StorageUtil.GetIntValue(akWorker, "WOSK_PaleDone_0", 0) > 0)
            ; A prior chest mutation cannot be reinterpreted as player credit.
            ; Retain the batch; Release reconciles it against that chest.
            return false
        endIf
        target = Game.GetPlayer()
        if !target || !WOSK_Pale.SawlogReady()
            return false
        endIf
        ; Freeze the migration destination before writing the new intent. A
        ; delayed readback must reconcile against this same player inventory.
        StorageUtil.SetFormValue(akWorker, "WOSK_PaleDelivery", target)
        used = 1
    elseIf taskId == "labor_building_materials"
        if !target || target != WOSK_Pale.MaterialChest() || !WOSK_Pale.DeliveryReady()
            return false
        endIf
        if qty < 7
            return false
        endIf
    else
        return false
    endIf
    Int[] counts = Counts(taskId, qty)
    ; Resolve the entire batch before the first inventory mutation.
    Int i = 0
    while i < used
        if !Game.GetFormFromFile(ItemId(taskId, i), "HearthFires.esm")
            return false
        endIf
        i += 1
    endwhile
    i = 0
    while i < used
        if counts[i] > 0 && StorageUtil.GetIntValue(akWorker, "WOSK_PaleDone_" + i, 0) != counts[i]
            Form item = Game.GetFormFromFile(ItemId(taskId, i), "HearthFires.esm")
            if !Reconciled(akWorker, target, item, i, counts[i], true)
                StorageUtil.SetIntValue(akWorker, "WOSK_PaleBefore_" + i, target.GetItemCount(item))
                StorageUtil.SetIntValue(akWorker, "WOSK_PaleIntent_" + i, 1)
                target.AddItem(item, counts[i], true)
                if !Reconciled(akWorker, target, item, i, counts[i], false)
                    return false
                endIf
            endIf
            StorageUtil.SetIntValue(akWorker, "WOSK_PaleDone_" + i, counts[i])
        endIf
        i += 1
    endwhile
    StorageUtil.UnsetIntValue(akWorker, "WOSK_PendingDeliveryQty")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleDeliveryV2")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleDeliveryTries")
    return true
EndFunction

; Closes a protected batch that cannot reach the estate: every part not yet
; delivered, and not found by reconciliation in the recorded destination, goes
; to akFallback. Takes the same permit as Deliver, so it never runs beside one.
Bool Function Release(Actor akWorker, ObjectReference akFallback) global
    if !ProtectedBatch(akWorker)
        return true
    endIf
    if !akFallback || StorageUtil.PluckIntValue(akWorker, "WOSK_PaleDeliveryLock", 0) != 1
        return false
    endIf
    Int qty = StorageUtil.GetIntValue(akWorker, "WOSK_PendingDeliveryQty", 0)
    string taskId = StorageUtil.GetStringValue(akWorker, "WOSK_TaskId", "")
    ObjectReference target = StorageUtil.GetFormValue(akWorker, "WOSK_PaleDelivery", None) as ObjectReference
    Int[] counts = Counts(taskId, qty)
    Int i = 0
    while i < 4
        Form item = Game.GetFormFromFile(ItemId(taskId, i), "HearthFires.esm")
        if counts[i] > 0 && item && StorageUtil.GetIntValue(akWorker, "WOSK_PaleDone_" + i, 0) != counts[i]
            Bool landed = target && Reconciled(akWorker, target, item, i, counts[i], false)
            if !landed
                akFallback.AddItem(item, counts[i], true)
            endIf
        endIf
        StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleDone_" + i)
        StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleIntent_" + i)
        StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleBefore_" + i)
        i += 1
    endwhile
    Debug.Trace("WOSK_PaleDelivery: released worker=" + akWorker + " task=" + taskId + " qty=" + qty + " to=" + akFallback)
    StorageUtil.UnsetIntValue(akWorker, "WOSK_PendingDeliveryQty")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleDeliveryV2")
    StorageUtil.UnsetIntValue(akWorker, "WOSK_PaleDeliveryTries")
    StorageUtil.SetIntValue(akWorker, "WOSK_PaleDeliveryLock", 1)
    return true
EndFunction
