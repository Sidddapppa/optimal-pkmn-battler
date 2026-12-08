import * as Sim from '../../../ps/sim/sim/index.ts';

// Expose the entire @pkmn/sim module on globalThis so Zig can call any API via eval.
(globalThis as any).PkmnSim = Sim;

// Handle registry for Battle instances so Zig can hold lightweight integer handles
// and clone/branch battles for decision-tree search without passing JS objects across FFI.
const battles = new Map<number, Sim.Battle>();
let nextBattleId = 1;

function getBattle(rawId: number | string): Sim.Battle {
  const id = Number(rawId);
  const battle = battles.get(id);
  if (!battle) {
    throw new Error(`Invalid battle handle: ${rawId}`);
  }
  return battle;
}

function getDex(rawGen: number | string) {
  const gen = Number(rawGen);
  return gen > 0 ? Sim.Dex.forGen(gen) : Sim.Dex;
}

(globalThis as any).__pkmnBridge = {
  // --- Dex ---
  dexGetSpecies(gen: number, name: string): string {
    const s = getDex(gen).species.get(name);
    return JSON.stringify({
      exists: s.exists,
      id: s.id,
      name: s.name,
      num: s.num,
      types: s.types,
      baseStats: s.baseStats,
      abilities: s.abilities,
      weightkg: s.weightkg,
      tier: s.tier,
    });
  },

  dexGetMove(gen: number, name: string): string {
    const m = getDex(gen).moves.get(name);
    return JSON.stringify({
      exists: m.exists,
      id: m.id,
      name: m.name,
      num: m.num,
      type: m.type,
      category: m.category,
      basePower: m.basePower,
      accuracy: m.accuracy,
      pp: m.pp,
      priority: m.priority,
      target: m.target,
    });
  },

  dexGetAbility(gen: number, name: string): string {
    const a = getDex(gen).abilities.get(name);
    return JSON.stringify({
      exists: a.exists,
      id: a.id,
      name: a.name,
      num: a.num,
      rating: a.rating,
    });
  },

  dexGetItem(gen: number, name: string): string {
    const i = getDex(gen).items.get(name);
    return JSON.stringify({
      exists: i.exists,
      id: i.id,
      name: i.name,
      num: i.num,
      gen: i.gen,
    });
  },

  dexGetFormat(name: string): string {
    const f = Sim.Dex.formats.get(name);
    return JSON.stringify({
      exists: f.exists,
      id: f.id,
      name: f.name,
      mod: f.mod,
      gameType: f.gameType,
      team: f.team ?? null,
    });
  },

  // --- Teams ---
  teamsPack(setsJson: string): string {
    const sets = JSON.parse(setsJson);
    return Sim.Teams.pack(sets);
  },

  teamsUnpack(packed: string): string {
    return JSON.stringify(Sim.Teams.unpack(packed));
  },

  teamsImport(text: string): string {
    return JSON.stringify(Sim.Teams.import(text));
  },

  teamsExport(setsJson: string): string {
    const sets = JSON.parse(setsJson);
    return Sim.Teams.export(sets);
  },

  teamsGenerate(format: string, seedJson?: string): string {
    const seed = seedJson ? JSON.parse(seedJson) : undefined;
    const team = Sim.Teams.generate(format, seed ? { seed } : undefined);
    return JSON.stringify(team);
  },

  // --- Battle ---
  battleCreate(optionsJson: string): number {
    const options = JSON.parse(optionsJson);
    const battle = new Sim.Battle(options);
    const id = nextBattleId++;
    battles.set(id, battle);
    return id;
  },

  battleClone(id: number): number {
    const src = getBattle(id);
    const clone = Sim.Battle.fromJSON(JSON.stringify(src.toJSON()));
    const newId = nextBattleId++;
    battles.set(newId, clone);
    return newId;
  },

  battleDestroy(rawId: number | string): boolean {
    return battles.delete(Number(rawId));
  },

  battleChoose(id: number, side: 'p1' | 'p2', choice: string): boolean {
    return getBattle(id).choose(side, choice);
  },

  battleMakeChoices(id: number, p1Choice?: string, p2Choice?: string): void {
    const battle = getBattle(id);
    const choices: string[] = [];
    if (p1Choice !== undefined && p1Choice !== '') choices.push(p1Choice);
    if (p2Choice !== undefined && p2Choice !== '') choices.push(p2Choice);
    battle.makeChoices(...choices);
  },

  battleGetState(id: number): string {
    const battle = getBattle(id);
    return JSON.stringify({
      ended: battle.ended,
      winner: battle.winner ?? null,
      turn: battle.turn,
      logLength: battle.log.length,
      p1Request: battle.p1?.activeRequest ?? null,
      p2Request: battle.p2?.activeRequest ?? null,
    });
  },

  battleGetLog(rawId: number | string, rawFromIndex: number | string = 0): string {
    const battle = getBattle(rawId);
    const fromIndex = Number(rawFromIndex) || 0;
    return battle.log.slice(fromIndex).join('\n');
  },

  battleToJSON(id: number): string {
    return JSON.stringify(getBattle(id).toJSON());
  },

  battleFromJSON(json: string): number {
    const battle = Sim.Battle.fromJSON(JSON.parse(json));
    const id = nextBattleId++;
    battles.set(id, battle);
    return id;
  },
};
