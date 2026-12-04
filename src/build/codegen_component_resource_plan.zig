//! Pure WIT resource transfer and terminal-cleanup facts.
const std = @import("std");
const value_plan = @import("codegen_component_value_plan.zig");

pub const TransferDirection = enum { own_in, own_out, borrow_in };
pub const ResourceTransferPolicy = struct {
    path: []const u32,
    direction: TransferDirection,
    drop_authority: bool,
};

pub const ResourceTransfer = struct {
    type_name: []const u8,
    direction: TransferDirection,
    drop_authority: bool,
    path: []const u32 = &.{},
};
pub const TerminalAction = enum { no_resource, drop_owned, retain_for_host };
pub const ResourceFacts = struct {
    transfers: []const ResourceTransfer,
    terminal_actions: []const TerminalAction,
};
pub const TerminalState = enum { pending, completed, failed, cancelled, early_dropped };
pub const TerminalEvent = enum { completed, failed, cancelled, early_drop };
pub const ResourcePlan = struct {
    transfers: []const ResourceTransfer,
    terminal_action: TerminalAction,
    terminal_state: TerminalState,
};

pub fn build_resource_plan_from_value_plan(
    allocator: std.mem.Allocator,
    payload: *const value_plan.ValuePlan,
    policies: []const ResourceTransferPolicy,
    terminal_action: TerminalAction,
) !ResourcePlan {
    try payload.validate();
    if (payload.resources.len != policies.len) return error.ResourceTransferPolicyMismatch;

    const transfers = try allocator.alloc(ResourceTransfer, payload.resources.len);
    defer allocator.free(transfers);
    const used_policies = try allocator.alloc(bool, policies.len);
    defer allocator.free(used_policies);
    @memset(used_policies, false);

    for (payload.resources, 0..) |resource, resource_index| {
        var matched_policy_index: ?usize = null;
        for (policies, 0..) |policy, policy_index| {
            if (!std.mem.eql(u32, resource.path, policy.path)) continue;
            if (matched_policy_index != null) return error.DuplicateResourceTransferPolicy;
            matched_policy_index = policy_index;
        }
        const policy_index = matched_policy_index orelse return error.MissingResourceTransferPolicy;
        if (used_policies[policy_index]) return error.DuplicateResourceTransferPolicy;
        used_policies[policy_index] = true;

        const policy = policies[policy_index];
        const expected_direction = switch (payload.direction) {
            .lower => switch (resource.mode) {
                .own => TransferDirection.own_in,
                .borrow => TransferDirection.borrow_in,
            },
            .lift => switch (resource.mode) {
                .own => TransferDirection.own_out,
                .borrow => return error.UnsupportedBorrowedResourceLift,
            },
        };
        if (policy.direction != expected_direction) return error.ResourceTransferDirectionMismatch;

        transfers[resource_index] = .{
            .type_name = resource.type_name,
            .direction = policy.direction,
            .drop_authority = policy.drop_authority,
            .path = resource.path,
        };
    }

    return build_resource_plan(allocator, .{
        .transfers = transfers,
        .terminal_actions = &.{terminal_action},
    });
}

pub fn build_resource_plan(allocator: std.mem.Allocator, facts: ResourceFacts) !ResourcePlan {
    if (facts.terminal_actions.len == 0) return error.MissingTerminalCleanup;
    if (facts.terminal_actions.len != 1) return error.DuplicateTerminalCleanup;
    if (facts.terminal_actions[0] == .no_resource and facts.transfers.len != 0) return error.ResourceCleanupActionMismatch;

    for (facts.transfers, 0..) |transfer, index| {
        if (transfer.type_name.len == 0) return error.InvalidResourceTransfer;
        if (transfer.direction == .borrow_in and transfer.drop_authority) {
            return error.BorrowCannotHaveDropAuthority;
        }
        if (!transfer.drop_authority) continue;
        for (facts.transfers[0..index]) |previous| {
            if (previous.drop_authority and
                std.mem.eql(u8, previous.type_name, transfer.type_name) and
                std.mem.eql(u32, previous.path, transfer.path))
            {
                return error.DuplicateResourceDropAuthority;
            }
        }
    }

    const has_drop_authority = for (facts.transfers) |transfer| {
        if (transfer.drop_authority) break true;
    } else false;
    if (facts.terminal_actions[0] == .drop_owned and !has_drop_authority) {
        return error.ResourceCleanupActionMismatch;
    }
    if (facts.terminal_actions[0] == .retain_for_host and has_drop_authority) {
        return error.ResourceCleanupActionMismatch;
    }

    const transfers = try allocator.alloc(ResourceTransfer, facts.transfers.len);
    var initialized: usize = 0;
    errdefer {
        for (transfers[0..initialized]) |transfer| deinit_transfer(allocator, transfer);
        allocator.free(transfers);
    }
    for (facts.transfers, 0..) |transfer, index| {
        transfers[index] = try clone_transfer(allocator, transfer);
        initialized += 1;
    }
    return .{
        .transfers = transfers,
        .terminal_action = facts.terminal_actions[0],
        .terminal_state = .pending,
    };
}

pub fn deinit_resource_plan(allocator: std.mem.Allocator, plan: ResourcePlan) void {
    for (plan.transfers) |transfer| deinit_transfer(allocator, transfer);
    allocator.free(plan.transfers);
}

fn clone_transfer(allocator: std.mem.Allocator, transfer: ResourceTransfer) !ResourceTransfer {
    const type_name = try allocator.dupe(u8, transfer.type_name);
    errdefer allocator.free(type_name);
    const path: []const u32 = if (transfer.path.len == 0) &.{} else try allocator.dupe(u32, transfer.path);
    return .{
        .type_name = type_name,
        .direction = transfer.direction,
        .drop_authority = transfer.drop_authority,
        .path = path,
    };
}

fn deinit_transfer(allocator: std.mem.Allocator, transfer: ResourceTransfer) void {
    allocator.free(transfer.type_name);
    if (transfer.path.len != 0) allocator.free(transfer.path);
}

pub fn claim_terminal(plan: *ResourcePlan, event: TerminalEvent) !void {
    if (plan.terminal_state != .pending) return error.TerminalAlreadyDecided;
    plan.terminal_state = switch (event) {
        .completed => .completed,
        .failed => .failed,
        .cancelled => .cancelled,
        .early_drop => .early_dropped,
    };
}
