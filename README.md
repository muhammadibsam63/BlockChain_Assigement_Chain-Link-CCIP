# Chainlink CCIP — Cross-Chain Messaging & Token Transfer

A complete smart-contract assignment implementing a cross-chain messaging and
token-transfer application on **Chainlink CCIP** (Cross-Chain Interoperability
Protocol), built with **Solidity 0.8.24** and **Foundry**. Smart contracts
only — no frontend, no backend.

> ⚠️ Educational assignment code. It has **not** been audited and is **not**
> claimed to be production-ready.

## 1. Project overview

Users can:

1. Send structured messages from one blockchain to another.
2. Receive and process messages securely (allowlisted source chain + sender).
3. Transfer CCIP-enabled tokens across chains together with a message.
4. Pay CCIP fees in the native token **or** in LINK.
5. Restrict communication to approved chains and sender/receiver contracts.
6. Track message IDs and their status on both sides.

## 2. What Chainlink CCIP is

Chainlink CCIP is a cross-chain interoperability protocol run by Chainlink's
decentralized oracle networks. A sender contract calls `ccipSend` on the
source chain's **CCIP Router**; Chainlink's committing/executing DONs observe
the message, reach consensus (with the Risk Management Network as an
independent safety check), and execute it on the destination chain by calling
`ccipReceive` on the receiver contract through the destination Router. This
project uses CCIP as the transport layer — it does not recreate any of
Chainlink's decentralized infrastructure.

## 3. How cross-chain messaging works

```
User ──sendMessage()──▶ CCIPSender ──ccipSend()──▶ CCIP Router (source)
                                                        │  Chainlink DONs
                                                        ▼
CCIPReceiver ◀──ccipReceive()── CCIP Router (destination)
```

Step by step:

1. The user calls `CCIPSender.sendMessage(destinationChainSelector, receiver, text, payFeesInLink)`,
   optionally attaching native tokens for the fee.
2. `CCIPSender` checks the pause state and the `CCIPManager` allowlists
   (destination chain + receiver), encodes a structured
   `CrossChainMessage` payload via `CCIPMessageHandler`, builds a
   `Client.EVM2AnyMessage` (official Chainlink `Client` library) and quotes
   the fee with `IRouterClient.getFee`.
3. The fee is collected exactly: native fee is forwarded to the router and
   any excess `msg.value` is refunded; LINK fee is pulled from the user with
   `transferFrom` and approved to the router.
4. `IRouterClient.ccipSend` returns a unique `messageId`, which is stored in
   `sentMessages` and emitted in `MessageSent`. Track it on the
   [CCIP Explorer](https://ccip.chain.link).
5. On the destination chain, the CCIP Router calls `ccipReceive` on
   `CCIPReceiver` (Chainlink's official `CCIPReceiver` base contract ensures
   only the router can call it).
6. `CCIPReceiver` validates the source chain and sender contract against the
   `CCIPManager` allowlists, rejects duplicates, decodes and validates the
   payload, stores it in `receivedMessages` and emits `MessageReceived`.
   A malformed payload is recorded as failed (`MessageProcessingFailed`) and
   consumed instead of reverting forever.

## 4. How token transfers work

`CCIPSender.sendMessageWithToken(...)` adds a `Client.EVMTokenAmount` to the
CCIP message. **A plain ERC20 transfer does not become cross-chain by itself.**
For a token to move through CCIP it must be CCIP-enabled on the lane:

1. Deploy `CrossChainToken` on both chains.
2. Deploy a Chainlink **BurnMintTokenPool** for the token on each chain.
3. Register the pool: claim token admin via `RegistryModuleOwnerCustom`,
   accept the admin role in the **TokenAdminRegistry**, then `setPool`.
4. Configure each pool with the remote chain selector, remote pool address
   and remote token address; authorize the pool as a minter on
   `CrossChainToken` (`setMinterAuthorized`).
5. At send time the source pool burns the tokens and the destination pool
   mints the same amount to the receiver (burn-and-mint model), atomically
   with the message callback.

Locally, `MockCCIPRouter` simulates this by moving tokens to the receiver
before delivering the message, which is what the tests assert.

## 5. Contract architecture

| Contract | Responsibility |
| --- | --- |
| `src/CCIPSender.sol` | Sends messages / token transfers via the CCIP Router; native + LINK fees; message-ID tracking; refunds. |
| `src/CCIPReceiver.sol` | Inherits Chainlink's `CCIPReceiver`; source/sender validation; duplicate protection; payload processing; token forwarding. |
| `src/CrossChainToken.sol` | ERC20 + burnable + pausable + supply cap; owner/authorized-minter (token pool) minting for burn-and-mint CCIP pools. |
| `src/CCIPManager.sol` | Router/LINK configuration, chain & sender/receiver & fee-token allowlists, access control, emergency pause. |
| `src/CCIPMessageHandler.sol` | Structured payload encode/decode, message-type & size validation, processed-message tracking. |
| `mocks/MockCCIPRouter.sol` | Test double implementing the official `IRouterClient`; fee collection + simulated delivery. Never deploy to a live network. |

## 6. Project structure

```
src/        CCIPSender, CCIPReceiver, CrossChainToken, CCIPManager, CCIPMessageHandler
test/       CCIPSender.t, CCIPReceiver.t, CrossChainToken.t, CCIPManager.t, CCIPIntegration.t (+ helpers/)
script/     DeploySender, DeployReceiver, DeployToken, ConfigureCCIP
mocks/      MockCCIPRouter
lib/        forge-std, openzeppelin-contracts, chainlink-ccip (installed, git-ignored)
foundry.toml, .env.example, .gitignore, README.md
```

## 7. Prerequisites

- [Foundry](https://book.getfoundry.sh/getting-started/installation) (`forge`, `cast`)
- Git
- For testnet deployment: testnet native tokens + testnet LINK on both
  networks (https://faucets.chain.link)

## 8. Installation

```bash
git clone <this-repo>
cd <this-repo>
```

## 9. Dependency installation

Pinned versions used by this project:

```bash
forge install foundry-rs/forge-std@v1.9.7
forge install OpenZeppelin/openzeppelin-contracts@v5.4.0
forge install smartcontractkit/chainlink-ccip@contracts-ccip-v1.6.0
```

Remappings are already configured in `foundry.toml`
(`@chainlink/contracts-ccip/contracts/` → `lib/chainlink-ccip/chains/evm/contracts/`,
plus the vendored OpenZeppelin IERC165 path Chainlink's `CCIPReceiver` imports).

## 10. Build and test

```bash
forge build
forge test -vvv
```

Actual results when this project was delivered (Foundry 1.10.1, solc 0.8.24):

- `forge build` — succeeds (only lint warnings).
- `forge test -vvv` — **44 tests passed, 0 failed, 0 skipped** across 5 suites.
- No live-network integration test was executed; all tests run locally
  against `MockCCIPRouter`. A live Fuji → Sepolia run requires funded
  testnet wallets and is described below as a manual step.

Test coverage includes: deployment, message sending, message receiving,
source-chain validation, invalid-sender rejection, unapproved-destination and
unapproved-receiver rejection, native fee payment + excess refund, LINK fee
payment, duplicate-message rejection, invalid-payload handling, token
transfer accounting, access control, pause/unpause, revert scenarios and
mock-router behaviour.

## 11. Deployment instructions (Avalanche Fuji → Ethereum Sepolia)

Verified CCIP testnet configuration (Chainlink CCIP Directory,
https://docs.chain.link/ccip/directory/testnet — re-verify before use):

| Network | Chain selector | CCIP Router | LINK |
| --- | --- | --- | --- |
| Avalanche Fuji | `14767482510784806043` | `0xF694E193200268f9a4868e4Aa017A0118C9a8177` | `0x0b9d5D9136855f6FEc3c0993feE6E9CE8a297846` |
| Ethereum Sepolia | `16015286601757825753` | `0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59` | `0x779877A7B0D9E8603169DdbD7836e478b4624789` |

```bash
cp .env.example .env   # fill RPC URLs; never commit .env
cast wallet import deployer --interactive

# 1) Destination (Sepolia): manager + receiver
CCIP_ROUTER=0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59 \
LINK_TOKEN=0x779877A7B0D9E8603169DdbD7836e478b4624789 \
forge script script/DeployReceiver.s.sol --rpc-url ethereum_sepolia --account deployer --broadcast

# 2) Source (Fuji): manager + sender
CCIP_ROUTER=0xF694E193200268f9a4868e4Aa017A0118C9a8177 \
LINK_TOKEN=0x0b9d5D9136855f6FEc3c0993feE6E9CE8a297846 \
forge script script/DeploySender.s.sol --rpc-url avalanche_fuji --account deployer --broadcast

# 3) Configure source manager: allow Sepolia + the receiver
MANAGER_ADDRESS=<fuji manager> DESTINATION_CHAIN_SELECTOR=16015286601757825753 \
RECEIVER_ADDRESS=<sepolia receiver> \
forge script script/ConfigureCCIP.s.sol --rpc-url avalanche_fuji --account deployer --broadcast

# 4) Configure destination manager: allow Fuji + the sender
MANAGER_ADDRESS=<sepolia manager> SOURCE_CHAIN_SELECTOR=14767482510784806043 \
SENDER_ADDRESS=<fuji sender> \
forge script script/ConfigureCCIP.s.sol --rpc-url ethereum_sepolia --account deployer --broadcast
```

Then send a message, e.g. with `cast send` calling
`sendMessage(uint64,address,string,bool)` on the Fuji sender with enough
native value for the fee (quote it first via `quoteFee`), or approve LINK and
pass `payFeesInLink = true`. Track the returned `messageId` on the CCIP
Explorer.

## 12. Environment variables

See `.env.example`. Network-specific values (router, LINK, selectors) live in
configuration/environment, never hard-coded in contracts. No private keys are
stored in this repository; scripts broadcast through a Foundry keystore
account (`--account deployer`).

## 13. Example message flow

1. Owner deploys manager+receiver on Sepolia, manager+sender on Fuji.
2. Owner allowlists: Fuji manager → Sepolia selector + receiver address;
   Sepolia manager → Fuji selector + sender address.
3. User calls `sendMessage(16015286601757825753, receiver, "Hello CCIP", false)`
   on Fuji with native fee attached.
4. Sender validates, quotes fee, calls router `ccipSend`, stores and emits
   the `messageId`, refunds excess fee.
5. Chainlink DONs deliver to Sepolia; router calls `ccipReceive`.
6. Receiver validates Fuji selector + sender contract, checks the message ID
   is new, decodes `"Hello CCIP"`, stores it, emits `MessageReceived`.

## 14. Security considerations

Provided by **Chainlink CCIP**:

- Decentralized message transport and consensus; Risk Management Network.
- Only the destination Router can invoke `ccipReceive` (official
  `CCIPReceiver` base contract).
- Authentic source-chain selector and sender bytes in every message.
- Token pool burn/mint or lock/release accounting for supported tokens.

Implemented by **this application**:

- Source-chain and sender-contract allowlists; destination-chain and
  receiver allowlists (`CCIPManager`).
- Application-layer duplicate/replay protection by `messageId`.
- Structured payload validation (message type, sender, size bounds);
  malformed payloads are recorded as failed, not retried forever.
- Access control (`Ownable`) for all configuration; emergency pause shared
  by sender and receiver; pausable token.
- Checks-effects-interactions, `ReentrancyGuard`, `SafeERC20`, exact-fee
  forwarding with excess refund, custom errors, input validation.
- Supply cap and restricted minting (owner / authorized token pool only).
- No hard-coded private keys or secrets; keystore-based deployment.

Note: pausing the receiver makes CCIP execution revert, so messages remain
eligible for manual re-execution after unpausing — by design.

## 15. Known limitations

- Not audited; educational code, not production-ready.
- `CrossChainToken` still needs BurnMintTokenPool deployment and
  TokenAdminRegistry registration on each live chain before CCIP will move
  it (documented above; not automated by the scripts).
- Receiver router is immutable (Chainlink base contract): changing routers
  requires redeploying the receiver.
- One manager per chain; allowlists are owner-managed (no multisig/timelock).
- Tests use a mock router; live CCIP delivery latency, fee volatility and
  manual-execution paths were not exercised on a testnet.
- Payload is a single structured message type set (text / token / arbitrary
  bytes up to 4 KB); no fragmentation or ordering guarantees beyond CCIP's.
