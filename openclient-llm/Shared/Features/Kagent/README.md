# kagent generated API

`Generated/` holds the SwiftProtobuf messages and Connect clients produced from the kagent protocol buffer
definitions. Nothing in that folder is hand-written: regenerate it with the procedure below whenever the pinned protos
change, and commit the output as produced.

The contract for how the feature uses these types is `specs/kagent.instructions.md`.

## Pins

| What | Value |
|---|---|
| kagent protos | `kagent-dev/kagent` at `f718be28e078327d30153460bdda8457232daa05` (tag `v1.0.2`) |
| `googleapis/googleapis` (import path only) | `44ad918362bdde7f074bad6f530febda91ae6150` |
| `bufbuild/protovalidate` (import path only) | `e2ee03ed5d6c691984e0518eb4cbe711341e7a2d` |
| `protoc` | 37.0 (`protobuf` Homebrew formula) |
| `protoc-gen-swift` | 1.43.0, from `apple/swift-protobuf` 1.43.0, the same version the app links |
| `protoc-gen-connect-swift` | 1.2.3, from `connectrpc/connect-swift` 1.2.3, the same version the app links |

The two generator versions must match the `Connect` and `SwiftProtobuf` package versions in
`openclient-llm.xcodeproj/project.pbxproj`. Bump them together.

## Protos included

| Proto | Why |
|---|---|
| `kagent/api/v1/common.proto` | Shared messages (`ResourceReference`, `PageRequest`, ...) |
| `kagent/api/v1/system.proto` | `SystemService` |
| `kagent/api/v1/agents.proto` | `AgentService` |
| `kagent/api/v1/agent_templates.proto` | `AgentTemplateService` |
| `kagent/api/v1/harnesses.proto` | `HarnessService` |
| `kagent/api/v1/sessions.proto` | `SessionService` |
| `kagent/api/v1/models.proto` | `ModelService` |
| `kagent/api/v1/runtime.proto` | Imported by `sessions.proto` |
| `api/ateapi/v1/ateapi.proto` | Messages imported by `system.proto`; its own services are out of scope |
| `a2a.proto` | `A2AService`, including the `SendStreamingMessage` server stream |

`buf/validate/validate.proto` and `google/api/*.proto` are needed on the import path to compile the kagent files, but
they only contribute options that the generators do not turn into Swift types, so their output is not generated. The
other kagent services (tools, sandboxes, checkpoints, scheduled runs, ...) are outside the MVP. Add one by appending its
`.proto` to the command below.

## Regenerate

One-time setup:

```sh
brew install protobuf swift-protobuf connect
```

Then, from a scratch directory that ends up with `kagent/`, `googleapis/` and `protovalidate/` side by side,
with `REPO` pointing at this checkout:

```sh
git clone --depth 1 --branch v1.0.2 https://github.com/kagent-dev/kagent.git
git clone https://github.com/googleapis/googleapis.git
git clone https://github.com/bufbuild/protovalidate.git
git -C googleapis checkout 44ad918362bdde7f074bad6f530febda91ae6150
git -C protovalidate checkout e2ee03ed5d6c691984e0518eb4cbe711341e7a2d

OUT="$REPO/openclient-llm/Shared/Features/Kagent/Generated"
rm -rf "$OUT"
mkdir -p "$OUT"

cd kagent/proto
P="-I . -I ../../googleapis -I ../../protovalidate/proto/protovalidate"
FILES="kagent/api/v1/common.proto kagent/api/v1/runtime.proto kagent/api/v1/system.proto \
  kagent/api/v1/agents.proto kagent/api/v1/agent_templates.proto kagent/api/v1/harnesses.proto \
  kagent/api/v1/sessions.proto kagent/api/v1/models.proto a2a.proto"

# Messages. ateapi.proto is compiled for its messages only, because system.proto uses them.
protoc $P --swift_out="$OUT" --swift_opt=Visibility=Public $FILES api/ateapi/v1/ateapi.proto

# Connect clients, for the kagent and A2A services only.
protoc $P --connect-swift_out="$OUT" \
  --connect-swift_opt=GenerateAsyncMethods=true,GenerateCallbackMethods=false,Visibility=Public \
  $FILES
```

The result is 17 files: a `.pb.swift` per proto and a `.connect.swift` per service proto except `common`, `runtime`, and
`ateapi`. After regenerating, update the pins above and the commit hash in
`openclient-llm/Shared/Resources/KAGENT-LICENSE.txt`, then build both apps.

## Using the generated types

- Import `Generated/` types only from `KagentRepository`, `KagentAPIClient`, and their tests, as the spec requires.
- kagent speaks gRPC-Web. Build the client with `ProtocolClientConfig(host:networkProtocol: .grpcWeb, codec: ProtoCodec())`;
  the `Connect` product carries gRPC-Web, so `ConnectNIO` is not needed. The host is `<base>/api`, because Connect appends
  each RPC path directly to it. `Auth/KagentConnectClientFactory` builds this client with `KagentHTTPClient` and the
  bearer-token interceptor; new code uses the factory instead of `URLSessionHTTPClient` directly.
- `A2AService.SendStreamingMessage` and `SubscribeToTask` are server-streaming RPCs. The generator covers them with
  `ServerOnlyAsyncStreamInterface`, so no hand-written streaming client is required.
  gRPC-Web does not carry client or bidirectional streaming, and the A2A service declares none.
