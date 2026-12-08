const std = @import("std");

const sim_bundle_js = @embedFile("sim.bundle.js");

const PkmnQjsCtx = opaque {};

extern "c" fn pkmn_qjs_new() ?*PkmnQjsCtx;
extern "c" fn pkmn_qjs_free(ctx: *PkmnQjsCtx) void;
extern "c" fn pkmn_qjs_eval(
    ctx: *PkmnQjsCtx,
    code: [*]const u8,
    code_len: usize,
    filename: [*:0]const u8,
    out_str: ?*?[*]u8,
    out_len: ?*usize,
    err_str: ?*?[*]u8,
) c_int;
extern "c" fn pkmn_qjs_call_bridge(
    ctx: *PkmnQjsCtx,
    fn_name: [*:0]const u8,
    args: ?[*]const [*]const u8,
    arg_lens: ?[*]const usize,
    argc: c_int,
    out_str: ?*?[*]u8,
    out_len: ?*usize,
    err_str: ?*?[*]u8,
) c_int;
extern "c" fn pkmn_qjs_free_str(s: ?[*]u8) void;

pub const BattleHandle = u32;

pub const SimError = error{
    InitFailed,
    JsException,
    InvalidHandle,
    OutOfMemory,
};

/// Embedded `@pkmn/sim` runtime backed by QuickJS-NG.
///
/// The full `@pkmn/sim` library is exposed on `globalThis.PkmnSim` (accessible via `eval`),
/// and common Dex, Teams, and Battle operations are wrapped as typed Zig methods.
pub const Sim = struct {
    allocator: std.mem.Allocator,
    ctx: *PkmnQjsCtx,
    last_error: ?[]u8 = null,

    pub fn init(allocator: std.mem.Allocator) SimError!Sim {
        const ctx = pkmn_qjs_new() orelse return SimError.InitFailed;
        var sim = Sim{
            .allocator = allocator,
            .ctx = ctx,
            .last_error = null,
        };
        errdefer sim.deinit();

        var err_ptr: ?[*]u8 = null;
        const rc = pkmn_qjs_eval(
            sim.ctx,
            sim_bundle_js.ptr,
            sim_bundle_js.len,
            "sim.bundle.js",
            null,
            null,
            &err_ptr,
        );
        if (rc != 0) {
            sim.captureError(err_ptr);
            return SimError.InitFailed;
        }
        return sim;
    }

    pub fn deinit(self: *Sim) void {
        if (self.last_error) |err_msg| {
            self.allocator.free(err_msg);
            self.last_error = null;
        }
        pkmn_qjs_free(self.ctx);
    }

    /// Returns the most recent JS exception message and stack trace, if any.
    pub fn getLastError(self: *const Sim) ?[]const u8 {
        return self.last_error;
    }

    fn clearError(self: *Sim) void {
        if (self.last_error) |err_msg| {
            self.allocator.free(err_msg);
            self.last_error = null;
        }
    }

    fn captureError(self: *Sim, err_ptr: ?[*]u8) void {
        self.clearError();
        if (err_ptr) |ptr| {
            defer pkmn_qjs_free_str(ptr);
            const slice = std.mem.span(@as([*:0]u8, @ptrCast(ptr)));
            self.last_error = self.allocator.dupe(u8, slice) catch null;
        }
    }

    /// Evaluates arbitrary JavaScript with full access to `globalThis.PkmnSim`.
    /// Caller owns the returned slice.
    pub fn eval(self: *Sim, code: []const u8) SimError![]u8 {
        self.clearError();
        var out_ptr: ?[*]u8 = null;
        var out_len: usize = 0;
        var err_ptr: ?[*]u8 = null;

        const rc = pkmn_qjs_eval(
            self.ctx,
            code.ptr,
            code.len,
            "<eval>",
            &out_ptr,
            &out_len,
            &err_ptr,
        );
        if (rc != 0) {
            self.captureError(err_ptr);
            return SimError.JsException;
        }
        defer pkmn_qjs_free_str(out_ptr);
        if (out_ptr) |ptr| {
            return try self.allocator.dupe(u8, ptr[0..out_len]);
        }
        return try self.allocator.dupe(u8, "");
    }

    /// Calls a method on `globalThis.__pkmnBridge` with UTF-8 string arguments.
    /// Caller owns the returned slice.
    pub fn callBridge(self: *Sim, fn_name: [:0]const u8, args: []const []const u8) SimError![]u8 {
        self.clearError();

        var ptrs_buf: [8][*]const u8 = undefined;
        var lens_buf: [8]usize = undefined;

        const use_heap = args.len > ptrs_buf.len;
        const ptrs = if (use_heap) try self.allocator.alloc([*]const u8, args.len) else ptrs_buf[0..args.len];
        defer if (use_heap) self.allocator.free(ptrs);
        const lens = if (use_heap) try self.allocator.alloc(usize, args.len) else lens_buf[0..args.len];
        defer if (use_heap) self.allocator.free(lens);

        for (args, 0..) |arg, i| {
            ptrs[i] = arg.ptr;
            lens[i] = arg.len;
        }

        var out_ptr: ?[*]u8 = null;
        var out_len: usize = 0;
        var err_ptr: ?[*]u8 = null;

        const rc = pkmn_qjs_call_bridge(
            self.ctx,
            fn_name.ptr,
            if (args.len > 0) ptrs.ptr else null,
            if (args.len > 0) lens.ptr else null,
            @intCast(args.len),
            &out_ptr,
            &out_len,
            &err_ptr,
        );
        if (rc != 0) {
            self.captureError(err_ptr);
            return SimError.JsException;
        }
        defer pkmn_qjs_free_str(out_ptr);
        if (out_ptr) |ptr| {
            return try self.allocator.dupe(u8, ptr[0..out_len]);
        }
        return try self.allocator.dupe(u8, "");
    }

    // --- Dex API ---

    pub fn dexGetSpecies(self: *Sim, gen: u8, name: []const u8) SimError![]u8 {
        var gen_buf: [8]u8 = undefined;
        const gen_str = std.fmt.bufPrint(&gen_buf, "{d}", .{gen}) catch unreachable;
        return self.callBridge("dexGetSpecies", &.{ gen_str, name });
    }

    pub fn dexGetMove(self: *Sim, gen: u8, name: []const u8) SimError![]u8 {
        var gen_buf: [8]u8 = undefined;
        const gen_str = std.fmt.bufPrint(&gen_buf, "{d}", .{gen}) catch unreachable;
        return self.callBridge("dexGetMove", &.{ gen_str, name });
    }

    pub fn dexGetAbility(self: *Sim, gen: u8, name: []const u8) SimError![]u8 {
        var gen_buf: [8]u8 = undefined;
        const gen_str = std.fmt.bufPrint(&gen_buf, "{d}", .{gen}) catch unreachable;
        return self.callBridge("dexGetAbility", &.{ gen_str, name });
    }

    pub fn dexGetItem(self: *Sim, gen: u8, name: []const u8) SimError![]u8 {
        var gen_buf: [8]u8 = undefined;
        const gen_str = std.fmt.bufPrint(&gen_buf, "{d}", .{gen}) catch unreachable;
        return self.callBridge("dexGetItem", &.{ gen_str, name });
    }

    pub fn dexGetFormat(self: *Sim, name: []const u8) SimError![]u8 {
        return self.callBridge("dexGetFormat", &.{name});
    }

    // --- Teams API ---

    pub fn teamsPack(self: *Sim, sets_json: []const u8) SimError![]u8 {
        return self.callBridge("teamsPack", &.{sets_json});
    }

    pub fn teamsUnpack(self: *Sim, packed_team: []const u8) SimError![]u8 {
        return self.callBridge("teamsUnpack", &.{packed_team});
    }

    pub fn teamsImport(self: *Sim, showdown_text: []const u8) SimError![]u8 {
        return self.callBridge("teamsImport", &.{showdown_text});
    }

    pub fn teamsExport(self: *Sim, sets_json: []const u8) SimError![]u8 {
        return self.callBridge("teamsExport", &.{sets_json});
    }

    pub fn teamsGenerate(self: *Sim, format: []const u8, seed_json: ?[]const u8) SimError![]u8 {
        if (seed_json) |seed| {
            return self.callBridge("teamsGenerate", &.{ format, seed });
        }
        return self.callBridge("teamsGenerate", &.{format});
    }

    // --- Battle API ---

    pub fn battleCreate(self: *Sim, options_json: []const u8) SimError!BattleHandle {
        const res = try self.callBridge("battleCreate", &.{options_json});
        defer self.allocator.free(res);
        return std.fmt.parseInt(BattleHandle, res, 10) catch SimError.InvalidHandle;
    }

    pub fn battleClone(self: *Sim, handle: BattleHandle) SimError!BattleHandle {
        var id_buf: [16]u8 = undefined;
        const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{handle}) catch unreachable;
        const res = try self.callBridge("battleClone", &.{id_str});
        defer self.allocator.free(res);
        return std.fmt.parseInt(BattleHandle, res, 10) catch SimError.InvalidHandle;
    }

    pub fn battleDestroy(self: *Sim, handle: BattleHandle) SimError!void {
        var id_buf: [16]u8 = undefined;
        const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{handle}) catch unreachable;
        const res = try self.callBridge("battleDestroy", &.{id_str});
        self.allocator.free(res);
    }

    pub fn battleChoose(self: *Sim, handle: BattleHandle, side: []const u8, choice: []const u8) SimError!bool {
        var id_buf: [16]u8 = undefined;
        const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{handle}) catch unreachable;
        const res = try self.callBridge("battleChoose", &.{ id_str, side, choice });
        defer self.allocator.free(res);
        return std.mem.eql(u8, res, "true");
    }

    pub fn battleMakeChoices(self: *Sim, handle: BattleHandle, p1_choice: []const u8, p2_choice: []const u8) SimError!void {
        var id_buf: [16]u8 = undefined;
        const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{handle}) catch unreachable;
        const res = try self.callBridge("battleMakeChoices", &.{ id_str, p1_choice, p2_choice });
        self.allocator.free(res);
    }

    pub fn battleGetState(self: *Sim, handle: BattleHandle) SimError![]u8 {
        var id_buf: [16]u8 = undefined;
        const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{handle}) catch unreachable;
        return self.callBridge("battleGetState", &.{id_str});
    }

    pub fn battleGetLog(self: *Sim, handle: BattleHandle, from_index: usize) SimError![]u8 {
        var id_buf: [16]u8 = undefined;
        const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{handle}) catch unreachable;
        var idx_buf: [24]u8 = undefined;
        const idx_str = std.fmt.bufPrint(&idx_buf, "{d}", .{from_index}) catch unreachable;
        return self.callBridge("battleGetLog", &.{ id_str, idx_str });
    }

    pub fn battleToJson(self: *Sim, handle: BattleHandle) SimError![]u8 {
        var id_buf: [16]u8 = undefined;
        const id_str = std.fmt.bufPrint(&id_buf, "{d}", .{handle}) catch unreachable;
        return self.callBridge("battleToJSON", &.{id_str});
    }

    pub fn battleFromJson(self: *Sim, json: []const u8) SimError!BattleHandle {
        const res = try self.callBridge("battleFromJSON", &.{json});
        defer self.allocator.free(res);
        return std.fmt.parseInt(BattleHandle, res, 10) catch SimError.InvalidHandle;
    }
};

test "Sim loads @pkmn/sim and exposes Dex, Teams, and Battle" {
    const allocator = std.testing.allocator;
    var sim = try Sim.init(allocator);
    defer sim.deinit();

    // 1. Direct eval check
    const exports_check = try sim.eval("typeof PkmnSim.Battle + ':' + typeof PkmnSim.Dex + ':' + typeof PkmnSim.Teams");
    defer allocator.free(exports_check);
    try std.testing.expectEqualStrings("function:object:object", exports_check);

    // 2. Dex species & move lookups across generations
    const pikachu_gen1 = try sim.dexGetSpecies(1, "Pikachu");
    defer allocator.free(pikachu_gen1);
    try std.testing.expect(std.mem.indexOf(u8, pikachu_gen1, "\"name\":\"Pikachu\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, pikachu_gen1, "\"Electric\"") != null);

    const tbolt_gen9 = try sim.dexGetMove(9, "Thunderbolt");
    defer allocator.free(tbolt_gen9);
    try std.testing.expect(std.mem.indexOf(u8, tbolt_gen9, "\"basePower\":90") != null);

    // 3. Teams pack/unpack roundtrip
    const team_json =
        \\[{"name":"Pikachu","species":"Pikachu","moves":["thunderbolt","quickattack"],"level":50}]
    ;
    const packed_team = try sim.teamsPack(team_json);
    defer allocator.free(packed_team);
    try std.testing.expect(packed_team.len > 0);

    const unpacked_team = try sim.teamsUnpack(packed_team);
    defer allocator.free(unpacked_team);
    try std.testing.expect(std.mem.indexOf(u8, unpacked_team, "Pikachu") != null);
}

test "Sim Battle execution and cloning for decision tree branching" {
    const allocator = std.testing.allocator;
    var sim = try Sim.init(allocator);
    defer sim.deinit();

    const battle_opts =
        \\{
        \\  "formatid": "gen9customgame",
        \\  "seed": [1, 2, 3, 4],
        \\  "p1": {
        \\    "name": "Alice",
        \\    "team": [
        \\      {"species": "Pikachu", "ability": "Static", "moves": ["thunderbolt", "quickattack"], "level": 50}
        \\    ]
        \\  },
        \\  "p2": {
        \\    "name": "Bob",
        \\    "team": [
        \\      {"species": "Squirtle", "ability": "Torrent", "moves": ["tackle", "watergun"], "level": 50}
        \\    ]
        \\  }
        \\}
    ;

    const b1 = try sim.battleCreate(battle_opts);
    defer sim.battleDestroy(b1) catch {};

    // In gen9customgame, Battle starts in Team Preview unless skipped; send team 1 first
    try sim.battleMakeChoices(b1, "team 1", "team 1");

    // Clone battle before making a choice (simulating tree branching)
    const b2 = try sim.battleClone(b1);
    defer sim.battleDestroy(b2) catch {};
    try std.testing.expect(b1 != b2);

    // Branch 1: Pikachu uses Thunderbolt (move 1)
    try sim.battleMakeChoices(b1, "move 1", "move 1");
    const log1 = try sim.battleGetLog(b1, 0);
    defer allocator.free(log1);
    try std.testing.expect(std.mem.indexOf(u8, log1, "Thunderbolt") != null);

    // Branch 2: Pikachu uses Quick Attack (move 2)
    try sim.battleMakeChoices(b2, "move 2", "move 1");
    const log2 = try sim.battleGetLog(b2, 0);
    defer allocator.free(log2);
    try std.testing.expect(std.mem.indexOf(u8, log2, "Quick Attack") != null);
    try std.testing.expect(std.mem.indexOf(u8, log2, "Thunderbolt") == null);
}
