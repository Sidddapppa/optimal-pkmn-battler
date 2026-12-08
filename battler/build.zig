const std = @import("std");

pub fn build(b: *std.Build) !void {
    const generation = b.option([]const u8, "generation", "Specify which generation") orelse "gen1";
    // const test_filters = b.option([]const []const u8, "test-filters", "Skip tests that do not match any filter") orelse &[0][]const u8{};

    const default_target_options = b.standardTargetOptions(.{});

    const wasm_source = b.fmt("src/{s}/wasm/exports.zig", .{generation});
    const wasm = b.addExecutable(.{
        .name = generation,
        .root_module = b.createModule(.{
            .root_source_file = b.path(wasm_source),
            .optimize = .fast,
            .target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .wasi }),
        }),
    });
    wasm.rdynamic = true;
    wasm.entry = .disabled;

    const tests_name = b.fmt("{s}_tests", .{generation});
    const tests_source = b.fmt("src/{s}/tests.zig", .{generation});
    const tests = b.addExecutable(.{
        .name = tests_name,
        .root_module = b.createModule(.{
            .root_source_file = b.path(tests_source),
            .optimize = .debug,
            .target = default_target_options,
        }),
    });

    const pkmn = b.dependency("pkmn", .{
        .showdown = false,
        .log = false,
        .chance = true,
        .calc = true,
    });
    const pkmn_mod = pkmn.module("pkmn");

    wasm.root_module.addImport("pkmn", pkmn_mod);
    tests.root_module.addImport("pkmn", pkmn_mod);

    const tree_source = b.fmt("src/{s}/tree/builder.zig", .{generation});
    const tree_import = [1]std.Build.Module.Import{.{ .name = "pkmn", .module = pkmn_mod }};
    wasm.root_module.addAnonymousImport("builder", .{
        .root_source_file = b.path(tree_source),
        .imports = &tree_import,
    });
    tests.root_module.addAnonymousImport("builder", .{
        .root_source_file = b.path(tree_source),
        .imports = &tree_import,
    });

    b.installArtifact(wasm);
    b.installArtifact(tests);

    const tests_step = b.step("test", "Run tests.zig");

    const run_tests = b.addRunArtifact(tests);
    run_tests.has_side_effects = true;

    tests_step.dependOn(&run_tests.step);
}
