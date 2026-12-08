const std = @import("std");
const json = std.json;

const pkmn = @import("pkmn");
const Species = pkmn.gen1.Species;
const Move = pkmn.gen1.Move;

pub const PokemonImport = struct {
    species: []const u8,
    dvs: struct { // Can't parse a JSON with less than 8 bits SMH
        atk: u16 = 15,
        def: u16 = 15,
        spc: u16 = 15,
        spe: u16 = 15,
    } = .{},
    exp: struct {
        hp: u16 = 0xFFFF,
        atk: u16 = 0xFFFF,
        def: u16 = 0xFFFF,
        spc: u16 = 0xFFFF,
        spe: u16 = 0xFFFF,
    } = .{},
    moves: [4][]const u8 = .{ "", "", "", "" },
};

pub const ParseResult = struct {
    valid: []PokemonImport,
    invalid_species: [][]const u8,
};

pub fn isValidSpecies(species: []const u8) bool {
    if (convert_species(species)) |s| return s != .None;
    return false;
}

/// Normalize common Showdown display spellings into the Gen 1 enum key names.
fn normalizeSpeciesName(raw: []const u8) []const u8 {
    if (std.ascii.eqlIgnoreCase(raw, "mr. mime") or std.ascii.eqlIgnoreCase(raw, "mr mime")) return "MrMime";
    if (std.ascii.eqlIgnoreCase(raw, "farfetch'd") or std.ascii.eqlIgnoreCase(raw, "farfetchd")) return "Farfetchd";
    if (std.ascii.eqlIgnoreCase(raw, "nidoran-f") or std.ascii.eqlIgnoreCase(raw, "nidoran-female")) return "NidoranF";
    if (std.ascii.eqlIgnoreCase(raw, "nidoran-m") or std.ascii.eqlIgnoreCase(raw, "nidoran-male")) return "NidoranM";
    return raw;
}

/// Format `/sprites/gen1/<filename>` for a Gen 1 `Species` into `buf`.
pub fn spritePathForSpecies(species: Species, buf: []u8) []const u8 {
    return switch (species) {
        .Farfetchd => std.fmt.bufPrint(buf, "/sprites/gen1/farfetch'd.PNG", .{}) catch "/sprites/gen1/farfetch'd.PNG",
        .MrMime => std.fmt.bufPrint(buf, "/sprites/gen1/mr.mime.PNG", .{}) catch "/sprites/gen1/mr.mime.PNG",
        .NidoranF => std.fmt.bufPrint(buf, "/sprites/gen1/nidoran-female.PNG", .{}) catch "/sprites/gen1/nidoran-female.PNG",
        .NidoranM => std.fmt.bufPrint(buf, "/sprites/gen1/nidoran-male.PNG", .{}) catch "/sprites/gen1/nidoran-male.PNG",
        else => blk: {
            const name = @tagName(species);
            const prefix = "/sprites/gen1/";
            const suffix = ".PNG";
            const total = prefix.len + name.len + suffix.len;
            if (total > buf.len) break :blk "";
            @memcpy(buf[0..prefix.len], prefix);
            for (name, 0..) |c, i| {
                buf[prefix.len + i] = std.ascii.toLower(c);
            }
            @memcpy(buf[prefix.len + name.len .. total], suffix);
            break :blk buf[0..total];
        },
    };
}

/// Format `/sprites/gen1/<filename>` for a species name string into `buf`.
pub fn spritePathFromName(species_name: []const u8, buf: []u8) []const u8 {
    const normalized = normalizeSpeciesName(std.mem.trim(u8, species_name, " \t\r\n"));
    if (convert_species(normalized)) |species| {
        if (species != .None) return spritePathForSpecies(species, buf);
    }
    const prefix = "/sprites/gen1/";
    const suffix = ".PNG";
    const total = prefix.len + normalized.len + suffix.len;
    if (total > buf.len) return "";
    @memcpy(buf[0..prefix.len], prefix);
    for (normalized, 0..) |c, i| {
        buf[prefix.len + i] = std.ascii.toLower(c);
    }
    @memcpy(buf[prefix.len + normalized.len .. total], suffix);
    return buf[0..total];
}

pub fn parseTeam(format: []const u8, text: []const u8, alloc: std.mem.Allocator) !ParseResult {
    const trimmed = std.mem.trim(u8, text, " \t\r\n");
    if (trimmed.len == 0) {
        return .{ .valid = &.{}, .invalid_species = &.{} };
    }
    if (std.mem.eql(u8, format, "Normal")) {
        return parseNormal(text, alloc);
    } else if (std.mem.eql(u8, format, "JSON")) {
        return parseJson(trimmed, alloc);
    } else {
        // Packed format is not yet implemented (matches previous Svelte placeholder)
        return .{ .valid = &.{}, .invalid_species = &.{} };
    }
}

pub fn parseNormal(text: []const u8, alloc: std.mem.Allocator) !ParseResult {
    var valid: std.ArrayList(PokemonImport) = .empty;
    var invalid: std.ArrayList([]const u8) = .empty;

    var current: PokemonImport = .{ .species = "" };
    var move_idx: usize = 0;

    var line_it = std.mem.splitScalar(u8, text, '\n');
    while (line_it.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0) {
            try flushPokemon(&current, &move_idx, &valid, &invalid, alloc);
            continue;
        }

        if (std.mem.startsWith(u8, line, "IVs:")) {
            const rest = std.mem.trim(u8, line["IVs:".len..], " \t");
            parseStatLine(rest, &current, true);
        } else if (std.mem.startsWith(u8, line, "EXP:")) {
            const rest = std.mem.trim(u8, line["EXP:".len..], " \t");
            parseStatLine(rest, &current, false);
        } else if (std.mem.startsWith(u8, line, "- ")) {
            if (move_idx < 4) {
                const move_name = std.mem.trim(u8, line[2..], " \t");
                current.moves[move_idx] = try alloc.dupe(u8, move_name);
                move_idx += 1;
            }
        } else if (current.species.len == 0) {
            const before_at = if (std.mem.indexOfScalar(u8, line, '@')) |idx| line[0..idx] else line;
            const species_trimmed = std.mem.trim(u8, before_at, " \t");
            const normalized = normalizeSpeciesName(species_trimmed);
            current.species = try alloc.dupe(u8, normalized);
        }
    }

    try flushPokemon(&current, &move_idx, &valid, &invalid, alloc);

    return .{
        .valid = try valid.toOwnedSlice(alloc),
        .invalid_species = try invalid.toOwnedSlice(alloc),
    };
}

fn flushPokemon(
    current: *PokemonImport,
    move_idx: *usize,
    valid: *std.ArrayList(PokemonImport),
    invalid: *std.ArrayList([]const u8),
    alloc: std.mem.Allocator,
) !void {
    if (current.species.len > 0) {
        if (isValidSpecies(current.species)) {
            try valid.append(alloc, current.*);
        } else {
            try invalid.append(alloc, current.species);
        }
    }
    current.* = .{ .species = "" };
    move_idx.* = 0;
}

fn parseStatLine(rest: []const u8, mon: *PokemonImport, is_iv: bool) void {
    var part_it = std.mem.splitScalar(u8, rest, '/');
    while (part_it.next()) |raw_part| {
        const part = std.mem.trim(u8, raw_part, " \t");
        if (part.len == 0) continue;
        var tok_it = std.mem.tokenizeAny(u8, part, " \t");
        const val_str = tok_it.next() orelse continue;
        const stat_str = tok_it.next() orelse continue;
        const val = std.fmt.parseInt(u16, val_str, 10) catch continue;

        if (is_iv) {
            if (std.ascii.eqlIgnoreCase(stat_str, "atk")) mon.dvs.atk = val else if (std.ascii.eqlIgnoreCase(stat_str, "def")) mon.dvs.def = val else if (std.ascii.eqlIgnoreCase(stat_str, "spc")) mon.dvs.spc = val else if (std.ascii.eqlIgnoreCase(stat_str, "spe")) mon.dvs.spe = val;
        } else {
            if (std.ascii.eqlIgnoreCase(stat_str, "hp")) mon.exp.hp = val else if (std.ascii.eqlIgnoreCase(stat_str, "atk")) mon.exp.atk = val else if (std.ascii.eqlIgnoreCase(stat_str, "def")) mon.exp.def = val else if (std.ascii.eqlIgnoreCase(stat_str, "spc")) mon.exp.spc = val else if (std.ascii.eqlIgnoreCase(stat_str, "spe")) mon.exp.spe = val;
        }
    }
}

pub fn parseJson(text: []const u8, alloc: std.mem.Allocator) !ParseResult {
    var valid: std.ArrayList(PokemonImport) = .empty;
    var invalid: std.ArrayList([]const u8) = .empty;

    const parsed = json.parseFromSlice(
        []PokemonImport,
        alloc,
        text,
        .{ .allocate = .alloc_always, .ignore_unknown_fields = true },
    ) catch {
        try invalid.append(alloc, "Invalid JSON");
        return .{
            .valid = try valid.toOwnedSlice(alloc),
            .invalid_species = try invalid.toOwnedSlice(alloc),
        };
    };

    for (parsed.value) |raw_mon| {
        var mon = raw_mon;
        const normalized = normalizeSpeciesName(std.mem.trim(u8, mon.species, " \t\r\n"));
        mon.species = try alloc.dupe(u8, normalized);
        if (isValidSpecies(mon.species)) {
            try valid.append(alloc, mon);
        } else {
            try invalid.append(alloc, mon.species);
        }
    }

    return .{
        .valid = try valid.toOwnedSlice(alloc),
        .invalid_species = try invalid.toOwnedSlice(alloc),
    };
}

pub fn convert_species(species: []const u8) ?Species {
    const string_to_enum = std.StaticStringMap(Species).initComptime(.{
        .{ "", Species.None },
        .{ "Bulbasaur", Species.Bulbasaur },
        .{ "Ivysaur", Species.Ivysaur },
        .{ "Venusaur", Species.Venusaur },
        .{ "Charmander", Species.Charmander },
        .{ "Charmeleon", Species.Charmeleon },
        .{ "Charizard", Species.Charizard },
        .{ "Squirtle", Species.Squirtle },
        .{ "Wartortle", Species.Wartortle },
        .{ "Blastoise", Species.Blastoise },
        .{ "Caterpie", Species.Caterpie },
        .{ "Metapod", Species.Metapod },
        .{ "Butterfree", Species.Butterfree },
        .{ "Weedle", Species.Weedle },
        .{ "Kakuna", Species.Kakuna },
        .{ "Beedrill", Species.Beedrill },
        .{ "Pidgey", Species.Pidgey },
        .{ "Pidgeotto", Species.Pidgeotto },
        .{ "Pidgeot", Species.Pidgeot },
        .{ "Rattata", Species.Rattata },
        .{ "Raticate", Species.Raticate },
        .{ "Spearow", Species.Spearow },
        .{ "Fearow", Species.Fearow },
        .{ "Ekans", Species.Ekans },
        .{ "Arbok", Species.Arbok },
        .{ "Pikachu", Species.Pikachu },
        .{ "Raichu", Species.Raichu },
        .{ "Sandshrew", Species.Sandshrew },
        .{ "Sandslash", Species.Sandslash },
        .{ "NidoranF", Species.NidoranF },
        .{ "Nidorina", Species.Nidorina },
        .{ "Nidoqueen", Species.Nidoqueen },
        .{ "NidoranM", Species.NidoranM },
        .{ "Nidorino", Species.Nidorino },
        .{ "Nidoking", Species.Nidoking },
        .{ "Clefairy", Species.Clefairy },
        .{ "Clefable", Species.Clefable },
        .{ "Vulpix", Species.Vulpix },
        .{ "Ninetales", Species.Ninetales },
        .{ "Jigglypuff", Species.Jigglypuff },
        .{ "Wigglytuff", Species.Wigglytuff },
        .{ "Zubat", Species.Zubat },
        .{ "Golbat", Species.Golbat },
        .{ "Oddish", Species.Oddish },
        .{ "Gloom", Species.Gloom },
        .{ "Vileplume", Species.Vileplume },
        .{ "Paras", Species.Paras },
        .{ "Parasect", Species.Parasect },
        .{ "Venonat", Species.Venonat },
        .{ "Venomoth", Species.Venomoth },
        .{ "Diglett", Species.Diglett },
        .{ "Dugtrio", Species.Dugtrio },
        .{ "Meowth", Species.Meowth },
        .{ "Persian", Species.Persian },
        .{ "Psyduck", Species.Psyduck },
        .{ "Golduck", Species.Golduck },
        .{ "Mankey", Species.Mankey },
        .{ "Primeape", Species.Primeape },
        .{ "Growlithe", Species.Growlithe },
        .{ "Arcanine", Species.Arcanine },
        .{ "Poliwag", Species.Poliwag },
        .{ "Poliwhirl", Species.Poliwhirl },
        .{ "Poliwrath", Species.Poliwrath },
        .{ "Abra", Species.Abra },
        .{ "Kadabra", Species.Kadabra },
        .{ "Alakazam", Species.Alakazam },
        .{ "Machop", Species.Machop },
        .{ "Machoke", Species.Machoke },
        .{ "Machamp", Species.Machamp },
        .{ "Bellsprout", Species.Bellsprout },
        .{ "Weepinbell", Species.Weepinbell },
        .{ "Victreebel", Species.Victreebel },
        .{ "Tentacool", Species.Tentacool },
        .{ "Tentacruel", Species.Tentacruel },
        .{ "Geodude", Species.Geodude },
        .{ "Graveler", Species.Graveler },
        .{ "Golem", Species.Golem },
        .{ "Ponyta", Species.Ponyta },
        .{ "Rapidash", Species.Rapidash },
        .{ "Slowpoke", Species.Slowpoke },
        .{ "Slowbro", Species.Slowbro },
        .{ "Magnemite", Species.Magnemite },
        .{ "Magneton", Species.Magneton },
        .{ "Farfetchd", Species.Farfetchd },
        .{ "Doduo", Species.Doduo },
        .{ "Dodrio", Species.Dodrio },
        .{ "Seel", Species.Seel },
        .{ "Dewgong", Species.Dewgong },
        .{ "Grimer", Species.Grimer },
        .{ "Muk", Species.Muk },
        .{ "Shellder", Species.Shellder },
        .{ "Cloyster", Species.Cloyster },
        .{ "Gastly", Species.Gastly },
        .{ "Haunter", Species.Haunter },
        .{ "Gengar", Species.Gengar },
        .{ "Onix", Species.Onix },
        .{ "Drowzee", Species.Drowzee },
        .{ "Hypno", Species.Hypno },
        .{ "Krabby", Species.Krabby },
        .{ "Kingler", Species.Kingler },
        .{ "Voltorb", Species.Voltorb },
        .{ "Electrode", Species.Electrode },
        .{ "Exeggcute", Species.Exeggcute },
        .{ "Exeggutor", Species.Exeggutor },
        .{ "Cubone", Species.Cubone },
        .{ "Marowak", Species.Marowak },
        .{ "Hitmonlee", Species.Hitmonlee },
        .{ "Hitmonchan", Species.Hitmonchan },
        .{ "Lickitung", Species.Lickitung },
        .{ "Koffing", Species.Koffing },
        .{ "Weezing", Species.Weezing },
        .{ "Rhyhorn", Species.Rhyhorn },
        .{ "Rhydon", Species.Rhydon },
        .{ "Chansey", Species.Chansey },
        .{ "Tangela", Species.Tangela },
        .{ "Kangaskhan", Species.Kangaskhan },
        .{ "Horsea", Species.Horsea },
        .{ "Seadra", Species.Seadra },
        .{ "Goldeen", Species.Goldeen },
        .{ "Seaking", Species.Seaking },
        .{ "Staryu", Species.Staryu },
        .{ "Starmie", Species.Starmie },
        .{ "MrMime", Species.MrMime },
        .{ "Scyther", Species.Scyther },
        .{ "Jynx", Species.Jynx },
        .{ "Electabuzz", Species.Electabuzz },
        .{ "Magmar", Species.Magmar },
        .{ "Pinsir", Species.Pinsir },
        .{ "Tauros", Species.Tauros },
        .{ "Magikarp", Species.Magikarp },
        .{ "Gyarados", Species.Gyarados },
        .{ "Lapras", Species.Lapras },
        .{ "Ditto", Species.Ditto },
        .{ "Eevee", Species.Eevee },
        .{ "Vaporeon", Species.Vaporeon },
        .{ "Jolteon", Species.Jolteon },
        .{ "Flareon", Species.Flareon },
        .{ "Porygon", Species.Porygon },
        .{ "Omanyte", Species.Omanyte },
        .{ "Omastar", Species.Omastar },
        .{ "Kabuto", Species.Kabuto },
        .{ "Kabutops", Species.Kabutops },
        .{ "Aerodactyl", Species.Aerodactyl },
        .{ "Snorlax", Species.Snorlax },
        .{ "Articuno", Species.Articuno },
        .{ "Zapdos", Species.Zapdos },
        .{ "Moltres", Species.Moltres },
        .{ "Dratini", Species.Dratini },
        .{ "Dragonair", Species.Dragonair },
        .{ "Dragonite", Species.Dragonite },
        .{ "Mewtwo", Species.Mewtwo },
        .{ "Mew", Species.Mew },
    });

    return string_to_enum.get(species);
}

pub fn convert_move(move: []const u8) ?Move {
    const string_to_enum = std.StaticStringMap(Move).initComptime(.{
        .{ "", Move.None },
        .{ "Pound", Move.Pound },
        .{ "Karate Chop", Move.KarateChop },
        .{ "Double Slap", Move.DoubleSlap },
        .{ "Comet Punch", Move.CometPunch },
        .{ "Mega Punch", Move.MegaPunch },
        .{ "Pay Day", Move.PayDay },
        .{ "Fire Punch", Move.FirePunch },
        .{ "Ice Punch", Move.IcePunch },
        .{ "Thunder Punch", Move.ThunderPunch },
        .{ "Scratch", Move.Scratch },
        .{ "Vise Grip", Move.ViseGrip },
        .{ "Guillotine", Move.Guillotine },
        .{ "Razor Wind", Move.RazorWind },
        .{ "Swords Dance", Move.SwordsDance },
        .{ "Cut", Move.Cut },
        .{ "Gust", Move.Gust },
        .{ "Wing Attack", Move.WingAttack },
        .{ "Whirlwind", Move.Whirlwind },
        .{ "Fly", Move.Fly },
        .{ "Bind", Move.Bind },
        .{ "Slam", Move.Slam },
        .{ "Vine Whip", Move.VineWhip },
        .{ "Stomp", Move.Stomp },
        .{ "Double Kick", Move.DoubleKick },
        .{ "Mega Kick", Move.MegaKick },
        .{ "Jump Kick", Move.JumpKick },
        .{ "Rolling Kick", Move.RollingKick },
        .{ "Sand Attack", Move.SandAttack },
        .{ "Headbutt", Move.Headbutt },
        .{ "Horn Attack", Move.HornAttack },
        .{ "Fury Attack", Move.FuryAttack },
        .{ "Horn Drill", Move.HornDrill },
        .{ "Tackle", Move.Tackle },
        .{ "Body Slam", Move.BodySlam },
        .{ "Wrap", Move.Wrap },
        .{ "Take Down", Move.TakeDown },
        .{ "Thrash", Move.Thrash },
        .{ "Double Edge", Move.DoubleEdge },
        .{ "Tail Whip", Move.TailWhip },
        .{ "Poison Sting", Move.PoisonSting },
        .{ "Twineedle", Move.Twineedle },
        .{ "Pin Missile", Move.PinMissile },
        .{ "Leer", Move.Leer },
        .{ "Bite", Move.Bite },
        .{ "Growl", Move.Growl },
        .{ "Roar", Move.Roar },
        .{ "Sing", Move.Sing },
        .{ "Supersonic", Move.Supersonic },
        .{ "Sonic Boom", Move.SonicBoom },
        .{ "Disable", Move.Disable },
        .{ "Acid", Move.Acid },
        .{ "Ember", Move.Ember },
        .{ "Flamethrower", Move.Flamethrower },
        .{ "Mist", Move.Mist },
        .{ "Water Gun", Move.WaterGun },
        .{ "Hydro Pump", Move.HydroPump },
        .{ "Surf", Move.Surf },
        .{ "Ice Beam", Move.IceBeam },
        .{ "Blizzard", Move.Blizzard },
        .{ "Psybeam", Move.Psybeam },
        .{ "Bubble Beam", Move.BubbleBeam },
        .{ "Aurora Beam", Move.AuroraBeam },
        .{ "Hyper Beam", Move.HyperBeam },
        .{ "Peck", Move.Peck },
        .{ "Drill Peck", Move.DrillPeck },
        .{ "Submission", Move.Submission },
        .{ "Low Kick", Move.LowKick },
        .{ "Counter", Move.Counter },
        .{ "Seismic Toss", Move.SeismicToss },
        .{ "Strength", Move.Strength },
        .{ "Absorb", Move.Absorb },
        .{ "Mega Drain", Move.MegaDrain },
        .{ "Leech Seed", Move.LeechSeed },
        .{ "Growth", Move.Growth },
        .{ "Razor Leaf", Move.RazorLeaf },
        .{ "SolarBeam", Move.SolarBeam },
        .{ "Poison Powder", Move.PoisonPowder },
        .{ "Stun Spore", Move.StunSpore },
        .{ "Sleep Powder", Move.SleepPowder },
        .{ "Petal Dance", Move.PetalDance },
        .{ "String Shot", Move.StringShot },
        .{ "Dragon Rage", Move.DragonRage },
        .{ "Fire Spin", Move.FireSpin },
        .{ "Thunder Shock", Move.ThunderShock },
        .{ "Thunderbolt", Move.Thunderbolt },
        .{ "Thunder Wave", Move.ThunderWave },
        .{ "Thunder", Move.Thunder },
        .{ "Rock Throw", Move.RockThrow },
        .{ "Earthquake", Move.Earthquake },
        .{ "Fissure", Move.Fissure },
        .{ "Dig", Move.Dig },
        .{ "Toxic", Move.Toxic },
        .{ "Confusion", Move.Confusion },
        .{ "Psychic", Move.Psychic },
        .{ "Hypnosis", Move.Hypnosis },
        .{ "Meditate", Move.Meditate },
        .{ "Agility", Move.Agility },
        .{ "Quick Attack", Move.QuickAttack },
        .{ "Rage", Move.Rage },
        .{ "Teleport", Move.Teleport },
        .{ "Night Shade", Move.NightShade },
        .{ "Mimic", Move.Mimic },
        .{ "Screech", Move.Screech },
        .{ "Double Team", Move.DoubleTeam },
        .{ "Recover", Move.Recover },
        .{ "Harden", Move.Harden },
        .{ "Minimize", Move.Minimize },
        .{ "Smokescreen", Move.Smokescreen },
        .{ "Confuse Ray", Move.ConfuseRay },
        .{ "Withdraw", Move.Withdraw },
        .{ "Defense Curl", Move.DefenseCurl },
        .{ "Barrier", Move.Barrier },
        .{ "Light Screen", Move.LightScreen },
        .{ "Haze", Move.Haze },
        .{ "Reflect", Move.Reflect },
        .{ "Focus Energy", Move.FocusEnergy },
        .{ "Bide", Move.Bide },
        .{ "Metronome", Move.Metronome },
        .{ "Mirror Move", Move.MirrorMove },
        .{ "Self Destruct", Move.SelfDestruct },
        .{ "Egg Bomb", Move.EggBomb },
        .{ "Lick", Move.Lick },
        .{ "Smog", Move.Smog },
        .{ "Sludge", Move.Sludge },
        .{ "Bone Club", Move.BoneClub },
        .{ "Fire Blast", Move.FireBlast },
        .{ "Waterfall", Move.Waterfall },
        .{ "Clamp", Move.Clamp },
        .{ "Swift", Move.Swift },
        .{ "Skull Bash", Move.SkullBash },
        .{ "Spike Cannon", Move.SpikeCannon },
        .{ "Constrict", Move.Constrict },
        .{ "Amnesia", Move.Amnesia },
        .{ "Kinesis", Move.Kinesis },
        .{ "Soft Boiled", Move.SoftBoiled },
        .{ "High Jump Kick", Move.HighJumpKick },
        .{ "Glare", Move.Glare },
        .{ "Dream Eater", Move.DreamEater },
        .{ "Poison Gas", Move.PoisonGas },
        .{ "Barrage", Move.Barrage },
        .{ "Leech Life", Move.LeechLife },
        .{ "Lovely Kiss", Move.LovelyKiss },
        .{ "Sky Attack", Move.SkyAttack },
        .{ "Transform", Move.Transform },
        .{ "Bubble", Move.Bubble },
        .{ "Dizzy Punch", Move.DizzyPunch },
        .{ "Spore", Move.Spore },
        .{ "Flash", Move.Flash },
        .{ "Psywave", Move.Psywave },
        .{ "Splash", Move.Splash },
        .{ "Acid Armor", Move.AcidArmor },
        .{ "Crabhammer", Move.Crabhammer },
        .{ "Explosion", Move.Explosion },
        .{ "Fury Swipes", Move.FurySwipes },
        .{ "Bonemerang", Move.Bonemerang },
        .{ "Rest", Move.Rest },
        .{ "Rock Slide", Move.RockSlide },
        .{ "Hyper Fang", Move.HyperFang },
        .{ "Sharpen", Move.Sharpen },
        .{ "Conversion", Move.Conversion },
        .{ "Tri Attack", Move.TriAttack },
        .{ "Super Fang", Move.SuperFang },
        .{ "Slash", Move.Slash },
        .{ "Substitute", Move.Substitute },
        .{ "Struggle", Move.Struggle },
    });

    return string_to_enum.get(move);
}


test "parseNormal handles CRLF, IVs, EXP, moves, and invalid species" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const sample =
        "Articuno\r\n" ++
        "IVs: 12 Atk / 10 Def / 14 Spc / 15 Spe\r\n" ++
        "EXP: 1000 HP / 2000 Atk\r\n" ++
        "- Ice Beam\r\n" ++
        "- Growl\r\n" ++
        "\r\n" ++
        "Mudkip\r\n" ++
        "- Tackle\r\n" ++
        "\r\n" ++
        "Mr. Mime\r\n" ++
        "- Psychic\r\n";

    const res = try parseNormal(sample, alloc);
    try std.testing.expectEqual(@as(usize, 2), res.valid.len);
    try std.testing.expectEqualStrings("Articuno", res.valid[0].species);
    try std.testing.expectEqual(@as(u16, 12), res.valid[0].dvs.atk);
    try std.testing.expectEqual(@as(u16, 10), res.valid[0].dvs.def);
    try std.testing.expectEqual(@as(u16, 14), res.valid[0].dvs.spc);
    try std.testing.expectEqual(@as(u16, 15), res.valid[0].dvs.spe);
    try std.testing.expectEqual(@as(u16, 1000), res.valid[0].exp.hp);
    try std.testing.expectEqual(@as(u16, 2000), res.valid[0].exp.atk);
    try std.testing.expectEqualStrings("Ice Beam", res.valid[0].moves[0]);
    try std.testing.expectEqualStrings("Growl", res.valid[0].moves[1]);

    try std.testing.expectEqualStrings("MrMime", res.valid[1].species);
    try std.testing.expectEqual(@as(usize, 1), res.invalid_species.len);
    try std.testing.expectEqualStrings("Mudkip", res.invalid_species[0]);
}

test "spritePathForSpecies handles special Gen 1 filenames" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("/sprites/gen1/articuno.PNG", spritePathForSpecies(.Articuno, &buf));
    try std.testing.expectEqualStrings("/sprites/gen1/mr.mime.PNG", spritePathForSpecies(.MrMime, &buf));
    try std.testing.expectEqualStrings("/sprites/gen1/farfetch'd.PNG", spritePathForSpecies(.Farfetchd, &buf));
    try std.testing.expectEqualStrings("/sprites/gen1/nidoran-female.PNG", spritePathForSpecies(.NidoranF, &buf));
    try std.testing.expectEqualStrings("/sprites/gen1/nidoran-male.PNG", spritePathForSpecies(.NidoranM, &buf));
}

test "parseJson parses valid and invalid pokemon" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    const json_input =
        \\[{"species":"Jynx","moves":["Ice Beam","","",""]},{"species":"Torchic","moves":["Ember","","",""]}]
    ;
    const res = try parseJson(json_input, alloc);
    try std.testing.expectEqual(@as(usize, 1), res.valid.len);
    try std.testing.expectEqualStrings("Jynx", res.valid[0].species);
    try std.testing.expectEqual(@as(usize, 1), res.invalid_species.len);
    try std.testing.expectEqualStrings("Torchic", res.invalid_species[0]);
}
