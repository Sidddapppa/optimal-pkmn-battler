const std = @import("std");
const pkmn = @import("pkmn");
const builder = @import("builder");
const import_mod = @import("battler_import");
const graph_mod = @import("battler_graph");

const base_alloc = std.heap.smp_allocator;
const seed: u64 = 1234;

pub const default_player_import =
    \\Articuno
    \\- Ice Beam
    \\- Growl
    \\- Tackle
    \\- Wrap
    \\
    \\Kingler
    \\- Sand Attack
    \\- Headbutt
    \\- Horn Attack
    \\- Tail Whip
    \\
    \\Rhyhorn
    \\- Rock Throw
    \\- Mist
    \\- Water Gun
    \\- Psybeam
;

pub const default_enemy_import =
    \\Jynx
    \\- Aurora Beam
    \\- Hyper Beam
    \\- Drill Peck
    \\- Peck
    \\
    \\Chansey
    \\- Counter
    \\- Seismic Toss
    \\- Strength
    \\- Absorb
    \\
    \\Goldeen
    \\- Razor Leaf
    \\- SolarBeam
    \\- Poison Powder
    \\- Fire Spin
;

pub const BoxMonView = struct {
    species: []const u8,
    sprite_path: []const u8,
};

pub const Snapshot = struct {
    player_format: []const u8,
    enemy_format: []const u8,
    player_raw: []const u8,
    enemy_raw: []const u8,
    player_box: []const BoxMonView,
    enemy_box: []const BoxMonView,
    invalid_player: []const []const u8,
    invalid_enemy: []const []const u8,
    status_message: []const u8,
    tree_svg: []const u8,
};

var mutex: std.Io.Mutex = .init;
var initialized: bool = false;
var import_arena: std.heap.ArenaAllocator = undefined;
var tree_arena: std.heap.ArenaAllocator = undefined;

var player_format: []const u8 = "Normal";
var enemy_format: []const u8 = "Normal";
var player_raw: []const u8 = default_player_import;
var enemy_raw: []const u8 = default_enemy_import;
var player_box: []import_mod.PokemonImport = &.{};
var enemy_box: []import_mod.PokemonImport = &.{};
var invalid_player: [][]const u8 = &.{};
var invalid_enemy: [][]const u8 = &.{};
var status_message: []const u8 = "";
var tree_svg: []const u8 = "";

fn ensureInitLocked() void {
    if (!initialized) {
        import_arena = std.heap.ArenaAllocator.init(base_alloc);
        tree_arena = std.heap.ArenaAllocator.init(base_alloc);
        initialized = true;
    }
}

pub fn importBoxes(
    io: std.Io,
    p_format: []const u8,
    p_raw: []const u8,
    e_format: []const u8,
    e_raw: []const u8,
) !void {
    mutex.lockUncancelable(io);
    defer mutex.unlock(io);
    ensureInitLocked();

    _ = import_arena.reset(.free_all);
    _ = tree_arena.reset(.free_all);
    const alloc = import_arena.allocator();

    player_format = try alloc.dupe(u8, if (p_format.len > 0) p_format else "Normal");
    enemy_format = try alloc.dupe(u8, if (e_format.len > 0) e_format else "Normal");
    player_raw = try alloc.dupe(u8, p_raw);
    enemy_raw = try alloc.dupe(u8, e_raw);

    const p_parsed = try import_mod.parseTeam(player_format, player_raw, alloc);
    const e_parsed = try import_mod.parseTeam(enemy_format, enemy_raw, alloc);

    player_box = p_parsed.valid;
    invalid_player = p_parsed.invalid_species;
    enemy_box = e_parsed.valid;
    invalid_enemy = e_parsed.invalid_species;

    tree_svg = "";
    status_message = try std.fmt.allocPrint(alloc, "Imported {d} player and {d} enemy Pokemon.", .{
        player_box.len,
        enemy_box.len,
    });
}

pub fn generateTree(io: std.Io, lead: u8) !void {
    mutex.lockUncancelable(io);
    defer mutex.unlock(io);
    ensureInitLocked();

    _ = tree_arena.reset(.free_all);
    const t_alloc = tree_arena.allocator();

    if (player_box.len == 0) {
        tree_svg = "";
        status_message = "Import some pokemon for the player first!";
        return;
    }
    if (enemy_box.len == 0) {
        tree_svg = "";
        status_message = "Import some pokemon for the enemy first!";
        return;
    }
    if (enemy_box.len > 6) {
        tree_svg = "";
        status_message = "TooManyEnemies (max 6)!";
        return;
    }

    var prep_arena = std.heap.ArenaAllocator.init(base_alloc);
    defer prep_arena.deinit();
    const prep_alloc = prep_arena.allocator();

    var lead_pokemon: pkmn.gen1.helpers.Pokemon = undefined;
    var has_lead = false;
    var box_list: std.ArrayList(pkmn.gen1.Pokemon) = .empty;
    var enemy_team: std.ArrayList(pkmn.gen1.helpers.Pokemon) = .empty;

    const effective_lead: usize = if (lead < player_box.len) lead else 0;

    for (player_box, 0..) |p_import, i| {
        if (import_mod.convert_species(p_import.species)) |valid_species| {
            var mon_moves: std.ArrayList(pkmn.gen1.Move) = .empty;
            for (p_import.moves) |move_str| {
                if (move_str.len == 0) continue;
                if (import_mod.convert_move(move_str)) |move| {
                    try mon_moves.append(prep_alloc, move);
                }
            }
            const moves_slice = try mon_moves.toOwnedSlice(prep_alloc);

            const dvs = pkmn.gen1.DVs{
                .atk = @intCast(@min(p_import.dvs.atk, 15)),
                .def = @intCast(@min(p_import.dvs.def, 15)),
                .spc = @intCast(@min(p_import.dvs.spc, 15)),
                .spe = @intCast(@min(p_import.dvs.spe, 15)),
            };

            if (i == effective_lead) {
                lead_pokemon = .{
                    .species = valid_species,
                    .moves = moves_slice,
                    .dvs = dvs,
                };
                has_lead = true;
            } else {
                try box_list.append(prep_alloc, pkmn.gen1.helpers.Pokemon.init(.{
                    .species = valid_species,
                    .moves = moves_slice,
                    .dvs = dvs,
                }));
            }
        }
    }

    for (enemy_box) |e_import| {
        if (import_mod.convert_species(e_import.species)) |valid_species| {
            var mon_moves: std.ArrayList(pkmn.gen1.Move) = .empty;
            for (e_import.moves) |move_str| {
                if (move_str.len == 0) continue;
                if (import_mod.convert_move(move_str)) |move| {
                    try mon_moves.append(prep_alloc, move);
                }
            }
            const moves_slice = try mon_moves.toOwnedSlice(prep_alloc);

            try enemy_team.append(prep_alloc, .{
                .species = valid_species,
                .moves = moves_slice,
                .dvs = pkmn.gen1.DVs{
                    .atk = @intCast(@min(e_import.dvs.atk, 15)),
                    .def = @intCast(@min(e_import.dvs.def, 15)),
                    .spc = @intCast(@min(e_import.dvs.spc, 15)),
                    .spe = @intCast(@min(e_import.dvs.spe, 15)),
                },
            });
        }
    }

    if (!has_lead or enemy_team.items.len == 0) {
        tree_svg = "";
        status_message = "No valid Pokemon available for battle!";
        return;
    }

    var prng = std.Random.DefaultPrng.init(seed);
    var battle = pkmn.gen1.helpers.Battle.init(
        prng.random().int(u64),
        &.{lead_pokemon},
        enemy_team.items,
    );

    var chance = pkmn.gen1.Chance(pkmn.Rational(u128)){ .probability = .{} };
    var calc = pkmn.gen1.Calc{};
    const options = pkmn.battle.options(
        pkmn.protocol.NULL,
        &chance,
        &calc,
    );

    const result = try battle.update(pkmn.Choice{}, pkmn.Choice{}, &options);

    const tree_root = try builder.optimal_decision_tree(
        battle,
        result,
        box_list.items,
        true,
        base_alloc,
    );
    defer builder.free_tree(tree_root, base_alloc);

    const rendered = try graph_mod.renderDecisionTreeSvg(tree_root, t_alloc);
    tree_svg = rendered.svg;
    status_message = try std.fmt.allocPrint(t_alloc, "Finished! ({d} nodes, depth {d})", .{
        rendered.node_count,
        rendered.max_depth,
    });
}

pub fn snapshot(io: std.Io, arena: std.mem.Allocator) !Snapshot {
    mutex.lockUncancelable(io);
    defer mutex.unlock(io);
    ensureInitLocked();

    const p_views = try arena.alloc(BoxMonView, player_box.len);
    for (player_box, 0..) |mon, i| {
        var buf: [64]u8 = undefined;
        p_views[i] = .{
            .species = try arena.dupe(u8, mon.species),
            .sprite_path = try arena.dupe(u8, import_mod.spritePathFromName(mon.species, &buf)),
        };
    }

    const e_views = try arena.alloc(BoxMonView, enemy_box.len);
    for (enemy_box, 0..) |mon, i| {
        var buf: [64]u8 = undefined;
        e_views[i] = .{
            .species = try arena.dupe(u8, mon.species),
            .sprite_path = try arena.dupe(u8, import_mod.spritePathFromName(mon.species, &buf)),
        };
    }

    const inv_p = try arena.alloc([]const u8, invalid_player.len);
    for (invalid_player, 0..) |s, i| inv_p[i] = try arena.dupe(u8, s);

    const inv_e = try arena.alloc([]const u8, invalid_enemy.len);
    for (invalid_enemy, 0..) |s, i| inv_e[i] = try arena.dupe(u8, s);

    return .{
        .player_format = try arena.dupe(u8, player_format),
        .enemy_format = try arena.dupe(u8, enemy_format),
        .player_raw = try arena.dupe(u8, player_raw),
        .enemy_raw = try arena.dupe(u8, enemy_raw),
        .player_box = p_views,
        .enemy_box = e_views,
        .invalid_player = inv_p,
        .invalid_enemy = inv_e,
        .status_message = try arena.dupe(u8, status_message),
        .tree_svg = try arena.dupe(u8, tree_svg),
    };
}
