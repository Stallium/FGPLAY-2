#pragma once
struct ScriptBinding;
// Startup reserves signal ownership once; no process-wide restore per game.
bool rpgmrInitializeSessionHost();
ScriptBinding *rpgmrBeginSessionImage();
bool rpgmrSessionCleanupComplete();
bool rpgmrReleaseSessionImage();
void rpgmrQuarantineSessionAfterNativeFailure();
void rpgmrQuarantineLauncher();
bool rpgmrCanRestoreHostDirectory();

// Sample permanent host only, after SDL/cwd retirement and before completion.
void rpgmrReportRetirement();
