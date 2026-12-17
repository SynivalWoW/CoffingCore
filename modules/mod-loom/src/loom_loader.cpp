void AddSC_loom_comm();
void AddSC_loom_progression();
void AddSC_loom_perks();
void AddSC_loom_checkpoints();

void Addmod_loomScripts()
{
    AddSC_loom_comm();
    AddSC_loom_progression();
    AddSC_loom_perks();
    // Checkpoint discovery and travel suspended; keep existing character discoveries intact.
}
