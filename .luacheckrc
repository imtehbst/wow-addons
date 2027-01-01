-- luacheck config for the wow-addons repo (Nags, BagDump; WoW Lua 5.1).
-- Run: luacheck .
std = "lua51"
max_line_length = 140
globals = { "NagsDB", "BagDump", "SlashCmdList", "SLASH_*" }
read_globals = {
  "BANK_CONTAINER", "C_AddOns", "C_ChatInfo", "C_Container", "C_Item", "C_QuestLog", "C_Secrets",
  "C_Spell", "C_Timer", "C_UnitAuras", "C_XMLUtil", "C_CVar", "C_DurationUtil", "ChatFontNormal",
  "CollapseQuestHeader",
  "CheckInteractDistance", "CreateColor", "CreateFrame", "DisableAddOn", "Enum", "ExpandQuestHeader",
  "GameTooltip", "GetBuildInfo", "GetContainerItemInfo", "GetContainerItemQuestInfo",
  "GetContainerNumSlots", "GetInventoryItemID", "GetItemCount", "GetItemInfo", "GetItemInfoInstant",
  "GetNumGroupMembers", "GetNumQuestLeaderBoards", "GetNumQuestLogEntries", "GetNumSubgroupMembers",
  "GetPartyAssignment", "GetQuestLogLeaderBoard", "GetQuestLogTitle", "GetQuestsCompleted",
  "GetRealmName", "GetSpellInfo", "GetSpellTexture", "GetTime", "GetUnitName", "GetWeaponEnchantInfo",
  "InCombatLockdown", "InterfaceOptionsFrame_OpenToCategory", "InterfaceOptions_AddCategory",
  "InterfaceOptionsFrame", "IsAddOnLoaded", "IsInGroup", "IsInInstance", "IsInRaid", "IsMounted",
  "IsPlayerSpell", "IsQuestFlaggedCompleted", "IsShiftKeyDown", "KEYRING_CONTAINER", "issecretvalue", "LoggingCombat",
  "NUM_BAG_SLOTS", "NUM_BANKBAGSLOTS", "PlaySound", "ReloadUI", "SOUNDKIT", "SendChatMessage",
  "Settings", "StaticPopupDialogs", "StaticPopup_Show", "TooltipDataProcessor",
  "UIParent", "UISpecialFrames", "UnitAffectingCombat", "UnitBuff", "UnitClass", "UnitDistanceSquared",
  "UnitExists", "UnitGroupRolesAssigned", "UnitHasVehicleUI", "UnitInRange", "UnitIsConnected",
  "UnitIsDeadOrGhost", "UnitIsFriend", "UnitIsUnit", "UnitIsVisible", "UnitLevel", "UnitName",
  "UnitOnTaxi", "time", "tinsert", "wipe",
}
