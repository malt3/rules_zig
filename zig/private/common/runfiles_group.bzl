"""Runfiles descriptions for Zig rules."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")

ZigRuntimeInfo = provider(
    doc = "Native runtime files selected by the Zig link action.",
    fields = {"libraries": "Depset of dynamic libraries, before merging dependency runfiles."},
)

def zig_runfiles_attrs(*attrs):
    """Restrict packaging aspects to the edges used to construct runfiles."""
    return {
        "_aspect_rule_hints": attr.label_list(default = [Label("//zig/private/common:runfiles_describer")]),
        "_runfiles_group_attrs": attr.string_list(default = list(attrs)),
    }

def _runtime_only(_ctx, dep):
    # deps and cdeps don't contribute default outputs (archives, headers, etc.).
    runfiles = dep[DefaultInfo].default_runfiles
    if not runfiles or not (runfiles.files or runfiles.symlinks or runfiles.root_symlinks or runfiles.empty_filenames):
        return None
    return describe.entry(name = dep.label, content = runfiles)

def _data_outputs(dep):
    # Only data edges add default outputs. Forward the dependency's groups
    # unchanged and describe just the files missing from its runtime tree.
    # Replacing its groups with a flattened closure would duplicate shared
    # data reached through a second path.
    info = dep[DefaultInfo]
    outputs = info.files
    if not outputs or (ZigRuntimeInfo in dep and info.files_to_run.executable):
        return None
    if info.default_runfiles and info.default_runfiles.files:
        runtime = {f: True for f in info.default_runfiles.files.to_list()}
        return depset([f for f in outputs.to_list() if f not in runtime])
    return depset(transitive = [outputs])

def _describe_runfiles(target, ctx):
    add = []
    attrs = ctx.rule.attr._runfiles_group_attrs
    executable_group = None
    executable = target[DefaultInfo].files_to_run.executable
    if executable:
        executable_group = ctx.label
        if "actual" in attrs:
            # The forwarding executable is a symlink to actual. Keep both
            # paths together so a packager can store the bytes just once.
            actual = ctx.rule.attr.actual
            if type(actual) == "list":
                actual = actual[0]
            if ZigRuntimeInfo in actual:
                executable_group = actual.label
        add.append(describe.entry(
            name = executable_group,
            content = depset([executable]),
            kind = "first_party",
            merge_affinity = "rules_zig",
        ))

    if ZigRuntimeInfo in target and target[ZigRuntimeInfo].libraries:
        # CcInfo may select a solib already present in default_runfiles.
        # Only inspect the closure when linking dynamic libraries under the aspect.
        inherited = [dep[DefaultInfo].default_runfiles.files for dep in ctx.rule.attr.deps + ctx.rule.attr.data]
        inherited.extend([dep[DefaultInfo].files for dep in ctx.rule.attr.data])
        seen = {f: True for f in depset(transitive = inherited).to_list()}
        libraries = [f for f in target[ZigRuntimeInfo].libraries.to_list() if f not in seen]
        if libraries:
            add.append(describe.entry(
                name = "rules_zig#native",
                content = depset(libraries),
                rank = describe.RANK_SHARED_DEPS,
                merge_affinity = "rules_zig",
            ))

    if "data" in attrs:
        for dep in ctx.rule.attr.data:
            outputs = _data_outputs(dep)
            if outputs:
                add.append(describe.entry(name = dep.label, content = outputs))

    return describe.node(
        add = add,
        merge_from = [describe.merge_from(name, fallback = _runtime_only) for name in attrs],
        executable_group = executable_group,
    )

zig_runfiles_describer = describe.make_describer_rule(describe = _describe_runfiles)
