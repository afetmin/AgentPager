#!/usr/bin/env node

import { spawn, spawnSync } from "node:child_process";
import { createHmac, randomUUID } from "node:crypto";
import { resolve } from "node:path";

const root = resolve(import.meta.dirname, "..");
const hookExecutable =
  process.env.AGENTPAGER_HOOK_EXECUTABLE ??
  resolve(root, "dist/AgentPager Bridge.app/Contents/MacOS/AgentPagerHooks");
const hookArguments = process.env.AGENTPAGER_HOOK_ARGUMENTS
  ? JSON.parse(process.env.AGENTPAGER_HOOK_ARGUMENTS)
  : [];
const hookSource = process.env.AGENTPAGER_HOOK_SOURCE ?? "codex";
const isClaude = hookSource === "claude";
const isAntigravity = hookSource === "antigravity";
const hookArgs = isClaude
  ? [...hookArguments, "--source", "claude"]
  : isAntigravity
    ? [...hookArguments, "--source", "antigravity"]
    : hookArguments;
const pairingURL =
  process.env.AGENTPAGER_PAIRING_URL ?? "http://127.0.0.1:49362/pairing";
const pairing = await fetch(pairingURL).then((response) => {
  if (!response.ok) {
    throw new Error(`配对端点返回 ${response.status}`);
  }
  return response.json();
});

const socket = new WebSocket(`ws://127.0.0.1:${pairing.port}`);
const taskID = `agentgrid-e2e-${Date.now()}`;
const deviceID = `agentgrid-e2e-${taskID}`;
let completed = false;
let closingExpected = false;
let livenessCheckStarted = false;
let sawRunning = false;
let sawApproval = false;
let controlAccepted = false;
let permissionAllowed = false;
let permissionStarted = false;
let controlSent = false;
let stopSent = false;
let sawSucceeded = false;
const timeout = setTimeout(() => {
  socket.close();
  console.error("未在限定时间内收到 Hook 状态");
  process.exitCode = 1;
}, Number(process.env.AGENTPAGER_E2E_TIMEOUT_MS ?? 5_000));

socket.addEventListener("open", () => {
  const events = isAntigravity
    ? [
        {
          conversationId: taskID,
          cwd: root,
          workspacePaths: [root],
          hookEventName: "SessionStart",
          lastUserInput: "本地端到端状态验证",
          modelName: "e2e",
        },
        {
          conversationId: taskID,
          cwd: root,
          workspacePaths: [root],
          hookEventName: "PreToolUse",
          toolCall: {
            id: "tool-e2e",
            name: "edit_file",
            args: { Path: `${root}/README.md` },
          },
        },
      ]
    : [
        {
          cwd: root,
          hook_event_name: "SessionStart",
          session_id: taskID,
          source: "cli",
          model: "e2e",
        },
        {
          cwd: root,
          hook_event_name: "PreToolUse",
          session_id: taskID,
          source: "cli",
          tool_name: "apply_patch",
          tool_use_id: "tool-e2e",
          tool_input: { description: "本地端到端状态验证" },
        },
      ];

  for (const event of events) {
    const result = spawnSync(hookExecutable, hookArgs, {
      input: JSON.stringify(event),
      encoding: "utf8",
    });
    if (result.status !== 0) {
      clearTimeout(timeout);
      socket.close();
      throw new Error(result.stderr || `Hook 退出码 ${result.status}`);
    }
    if (isAntigravity) {
      const parsed = JSON.parse(result.stdout.trim());
      if (event.hookEventName === "PreToolUse" && parsed.decision !== "allow") {
        clearTimeout(timeout);
        socket.close();
        throw new Error(`Antigravity PreToolUse 未返回 decision=allow：${result.stdout}`);
      }
    }
  }
});

function startPermissionRequest() {
  permissionStarted = true;
  const child = spawn(hookExecutable, hookArgs, {
    stdio: ["pipe", "pipe", "pipe"],
  });
  let stdout = "";
  let stderr = "";
  child.stdout.setEncoding("utf8");
  child.stderr.setEncoding("utf8");
  child.stdout.on("data", (chunk) => {
    stdout += chunk;
  });
  child.stderr.on("data", (chunk) => {
    stderr += chunk;
  });
  child.on("close", (code) => {
    if (code !== 0) {
      clearTimeout(timeout);
      socket.close();
      throw new Error(stderr || `权限 Hook 退出码 ${code}`);
    }
    // Codex 输出 decision=allow，Claude Code 输出 behavior=allow。
    permissionAllowed =
      stdout.includes('"decision":"allow"') ||
      stdout.includes('"behavior":"allow"');
    maybeFinish();
  });
  child.stdin.end(
    JSON.stringify({
      cwd: root,
      hook_event_name: "PermissionRequest",
      session_id: taskID,
      source: "cli",
      tool_name: "exec_command",
      tool_use_id: "permission-e2e",
      tool_input: { description: "仅用于验证手机反向审批链路" },
    }),
  );
}

function sendApproval() {
  controlSent = true;
  const messageId = randomUUID();
  const sentAt = Date.now();
  const sequence = 1;
  const nonce = randomUUID();
  const payload = { action: "approve", taskID };
  const payloadText = JSON.stringify(payload);
  const signingText = [
    "1",
    messageId.toLowerCase(),
    String(sentAt),
    deviceID,
    String(sequence),
    nonce,
    "control.request",
    payloadText,
  ].join("\n");
  const signature = createHmac(
    "sha256",
    Buffer.from(pairing.secret, "base64"),
  )
    .update(signingText)
    .digest("base64");

  socket.send(
    JSON.stringify({
      version: 1,
      messageId,
      type: "control.request",
      sentAt,
      deviceId: deviceID,
      sequence,
      nonce,
      payload,
      signature,
    }),
  );
}

function sendStop() {
  stopSent = true;
  const payload = isAntigravity
    ? {
        conversationId: taskID,
        cwd: root,
        workspacePaths: [root],
        hookEventName: "Stop",
        terminationReason: "NO_TOOL_CALL",
        error: "",
        fullyIdle: true,
      }
    : {
        cwd: root,
        hook_event_name: "Stop",
        session_id: taskID,
        source: "cli",
      };
  const result = spawnSync(hookExecutable, hookArgs, {
    input: JSON.stringify(payload),
    encoding: "utf8",
  });
  if (result.status !== 0) {
    clearTimeout(timeout);
    socket.close();
    throw new Error(result.stderr || `结束 Hook 退出码 ${result.status}`);
  }
  if (isAntigravity) {
    JSON.parse(result.stdout.trim());
  }
}

function maybeFinish() {
  if (completed || livenessCheckStarted || !sawRunning) {
    return;
  }
  if (!isAntigravity && (!sawApproval || !controlAccepted || !permissionAllowed)) {
    return;
  }
  if (!stopSent) {
    sendStop();
    return;
  }
  if (!sawSucceeded) {
    return;
  }
  livenessCheckStarted = true;
  clearTimeout(timeout);
  closingExpected = true;
  socket.close();
  setTimeout(async () => {
    try {
      const response = await fetch(pairingURL);
      if (!response.ok) {
        throw new Error(`Bridge 返回 ${response.status}`);
      }
      completed = true;
      console.log(
        isAntigravity
          ? "端到端通过：Antigravity 状态同步、stdout JSON 契约、结束收敛与关闭帧存活"
          : "端到端通过：状态同步、反向审批、结束收敛与关闭帧存活",
      );
    } catch (error) {
      console.error(`Bridge 在关闭帧后退出：${error.message}`);
      process.exitCode = 1;
    }
  }, 500);
}

socket.addEventListener("message", (event) => {
  const envelope = JSON.parse(String(event.data));
  if (
    envelope.type === "control.ack" &&
    envelope.payload.result === "accepted"
  ) {
    controlAccepted = true;
    maybeFinish();
    return;
  }
  if (envelope.type !== "state.snapshot") {
    return;
  }

  const task = envelope.payload.tasks.find((candidate) => candidate.id === taskID);
  if (isAntigravity && task && task.source !== "antigravity") {
    clearTimeout(timeout);
    socket.close();
    throw new Error(`期望 source=antigravity，实际收到 ${task.source}`);
  }
  if (task?.lifecycle === "running" && task?.activity === "editing") {
    sawRunning = true;
    if (!isAntigravity && !permissionStarted) {
      startPermissionRequest();
    }
  }
  if (task?.lifecycle === "waitingApproval") {
    sawApproval = true;
    if (!controlSent) {
      sendApproval();
    }
  }
  if (task?.lifecycle === "succeeded") {
    sawSucceeded = true;
  }
  maybeFinish();
});

socket.addEventListener("error", (event) => {
  if (completed || closingExpected) {
    return;
  }
  clearTimeout(timeout);
  console.error(
    `无法连接 AgentPager Bridge${
      event.error?.message ? `：${event.error.message}` : ""
    }`,
  );
  process.exitCode = 1;
});
