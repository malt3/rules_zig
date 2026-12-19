"""Runfiles descriptions for Zig rules."""

load("@rules_runfiles_group//runfiles_group:describe.bzl", "describe")

ZigRuntimeInfo = provider(
    doc = "Native runtime files selected by the Zig link action.",
    fields = {
        "owner": "Label of the original link target, preserved through forwarding rules.",
        "is_shared_library": "Whether the link output is a shared library.",
        "libraries": "Depset of dynamic libraries, before merging dependency runfiles.",
    },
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
    return outputs

def _describe_runfiles(target, ctx):
    add = []
    attrs = ctx.rule.attr._runfiles_group_attrs
    executable_group = None
    executable = target[DefaultInfo].files_to_run.executable
    if executable:
        # Keep the entire launcher chain with the executable it points to.
        # A packager can then store the executable bytes just once.
        executable_group = target[ZigRuntimeInfo].owner if ZigRuntimeInfo in target else ctx.label
        add.append(describe.entry(
            name = executable_group,
            content = depset([executable]),
            kind = "first_party",
            merge_affinity = "rules_zig",
        ))

    native = {}
    if ZigRuntimeInfo in target and target[ZigRuntimeInfo].owner == ctx.label and target[ZigRuntimeInfo].libraries:
        # CcInfo may select a solib already present in default_runfiles.
        # Only inspect the closure when linking dynamic libraries under the aspect.
        inherited = [dep[DefaultInfo].default_runfiles.files for dep in ctx.rule.attr.deps + ctx.rule.attr.data]
        inherited.extend([dep[DefaultInfo].files for dep in ctx.rule.attr.data])
        seen = {f: True for f in depset(transitive = inherited).to_list()}
        for library in target[ZigRuntimeInfo].libraries.to_list():
            if library not in seen:
                # Use the artifact owner, even for libraries arriving through
                # a transitive CcInfo. Only ownerless artifacts lack a label.
                native.setdefault(library.owner or "rules_zig#native", []).append(library)

    if "data" in attrs:
        for dep in ctx.rule.attr.data:
            outputs = _data_outputs(dep)
            if not outputs:
                continue

            # Bazel may also expose a shared object through a solib symlink.
            # Preserve both paths in one group so they can share the bytes.
            if ZigRuntimeInfo in dep and dep[ZigRuntimeInfo].is_shared_library:
                native.setdefault(dep[ZigRuntimeInfo].owner, []).extend(outputs.to_list())
            else:
                add.append(describe.entry(name = dep.label, content = outputs))

    for owner, libraries in native.items():
        add.append(describe.entry(
            name = owner,
            content = depset(libraries),
            rank = describe.RANK_SHARED_DEPS,
            merge_affinity = "rules_zig",
        ))

    return describe.node(
        add = add,
        merge_from = [describe.merge_from(name, fallback = _runtime_only) for name in attrs],
        executable_group = executable_group,
    )

zig_runfiles_describer = describe.make_describer_rule(describe = _describe_runfiles)
