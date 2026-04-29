// Publish darbitex Supra v0.2.1 to MAINNET via 1/5 multisig MultisigPayload tx pattern.
// 0x0047 (one of 5 owners) proposes + executes since threshold=1.
//
// Pattern adopted from D Supra `03_deploy_mainnet.js` submitMultisig helper.

const fs = require('fs');
const { SupraClient, SupraAccount, BCS, TxnBuilderTypes, HexString } = require('supra-l1-sdk');

const RPC = 'https://rpc-mainnet.supra.com';
const KEY = process.env.DEPLOYER_KEY;
if (!KEY) { console.error('DEPLOYER_KEY env var required'); process.exit(1); }
const PAYLOAD = '/tmp/darbitex-supra-mainnet-publish.json';
const MULTISIG = '0x7599baa7163c9a7ed764979c14ea4731180cae919adec75af4a4f44975117807';
const FUND_MULTISIG  = 1_000_000_000n;        // 10 SUPRA → publisher (gas budget)
const FUND_FLOOR     =   500_000_000n;        // skip if multisig FA >= 5 SUPRA

async function balFA(addr) {
  const r = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      function: '0x1::primary_fungible_store::balance',
      type_arguments: ['0x1::fungible_asset::Metadata'],
      arguments: [addr, '0xa'],
    }),
  });
  return BigInt((await r.json()).result?.[0] ?? '0');
}

async function balCoin(addr) {
  try {
    const r = await fetch(`${RPC}/rpc/v1/view`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        function: '0x1::coin::balance',
        type_arguments: ['0x1::supra_coin::SupraCoin'],
        arguments: [addr],
      }),
    });
    return BigInt((await r.json()).result?.[0] ?? '0');
  } catch { return 0n; }
}

async function pollTx(c, sender, hash) {
  for (let i = 0; i < 25; i++) {
    await new Promise(r => setTimeout(r, 3000));
    try { const d = await c.getTransactionDetail(sender.address(), hash); if (d && d.status !== 'Pending') return d; } catch {}
  }
  return null;
}

async function submit(c, sender, label, modAddrModName, fn, args, typeArgs = [], maxGas = 5_000n) {
  const info = await c.getAccountInfo(sender.address());
  const [modAddr, modName] = modAddrModName.split('::');
  const tx = await c.createSerializedRawTxObject(
    sender.address(), info.sequence_number, modAddr, modName, fn, typeArgs, args,
    { maxGas, gasUnitPrice: 10_000n }
  );
  console.log(`  → ${label}...`);
  let r;
  try {
    r = await c.sendTxUsingSerializedRawTransaction(sender, tx,
      { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  } catch (e) { console.error(`     submit ERR:`, e.response?.status, JSON.stringify(e.response?.data).slice(0, 400)); return null; }
  const d = await pollTx(c, sender, r.txHash);
  console.log(`     ${d?.status} gas=${d?.gasUsed} tx=${r.txHash}`);
  if (d?.status !== 'Success') console.log(`     vm: ${d?.vm_status}`);
  return d;
}

async function submitMultisig(c, sender, label, multisigAddr, modAddrModName, fn, typeArgs, args, maxGas = 100_000n) {
  const [modAddr, modName] = modAddrModName.split('::');
  // Step 1: PROPOSE via multisig_account::create_transaction (sender auto-votes approve)
  const info1 = await c.getAccountInfo(sender.address());
  const proposeTx = await c.createSerializedRawTxObjectToCreateMultisigTx(
    sender.address(), info1.sequence_number,
    new HexString(multisigAddr),
    modAddr, modName, fn, typeArgs, args,
    { maxGas: 5_000n, gasUnitPrice: 100_000n }
  );
  console.log(`  → [propose] ${label}...`);
  const r1 = await c.sendTxUsingSerializedRawTransaction(sender, proposeTx,
    { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  const d1 = await pollTx(c, sender, r1.txHash);
  if (d1?.status !== 'Success') {
    console.error(`     propose FAILED: ${d1?.vm_status} tx=${r1.txHash}`);
    return null;
  }
  console.log(`     ✓ propose gas=${d1.gasUsed} tx=${r1.txHash}`);

  // Step 2: EXECUTE via Multisig payload tx type
  const info2 = await c.getAccountInfo(sender.address());
  const execTx = c.createSerializedMultisigPayloadRawTxObject(
    sender.address(), info2.sequence_number,
    new HexString(multisigAddr),
    modAddr, modName, fn, typeArgs, args,
    { maxGas, gasUnitPrice: 10_000n }
  );
  console.log(`  → [execute] ${label}...`);
  const r2 = await c.sendTxUsingSerializedRawTransaction(sender, execTx,
    { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  const d2 = await pollTx(c, sender, r2.txHash);
  if (d2?.status !== 'Success') {
    console.error(`     execute FAILED: ${d2?.vm_status} tx=${r2.txHash}`);
    return null;
  }
  console.log(`     ✓ execute gas=${d2.gasUsed} tx=${r2.txHash}`);
  return d2;
}

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  console.log(`chain_id: ${c.chainId.value} (mainnet)`);
  console.log(`sender (owner of 5): ${sender.address().toString()}`);
  console.log(`multisig: ${MULTISIG}`);

  // === Step 1: NO multisig fund needed ===
  // Multisig does NOT pay gas — sender (owner) pays for both propose + execute.
  // Multisig is just the authority context for the entry-fn call.
  console.log('\n=== STEP 1: skip multisig fund (sender pays all gas) ===');
  const senderBal = await balFA(sender.address().toString());
  console.log(`  sender balance: ${Number(senderBal)/1e8} SUPRA`);

  // === Step 2: build inner publish payload ===
  console.log('\n=== STEP 2: build publish payload ===');
  const p = JSON.parse(fs.readFileSync(PAYLOAD, 'utf8'));
  if (p.function_id !== '0x1::code::publish_package_txn') throw new Error(`unexpected function_id: ${p.function_id}`);
  const metadata = Uint8Array.from(Buffer.from(p.args[0].value.slice(2), 'hex'));
  const moduleHexes = p.args[1].value;
  const modules = moduleHexes.map(h => Uint8Array.from(Buffer.from(h.slice(2), 'hex')));
  console.log(`  metadata: ${metadata.length}B, modules: ${modules.length} (${modules.map(m=>m.length).join(',')})`);

  const arg0 = BCS.bcsSerializeBytes(metadata);
  const ser1 = new BCS.Serializer();
  ser1.serializeU32AsUleb128(modules.length);
  for (const m of modules) {
    const inner = BCS.bcsSerializeBytes(m);
    ser1.serializeFixedBytes(inner);
  }
  const arg1 = ser1.getBytes();

  // === Step 3: publish via multisig 1/5 ===
  console.log('\n=== STEP 3: multisig publish ===');
  const result = await submitMultisig(c, sender, 'publish_package_txn',
    MULTISIG, '0x1::code', 'publish_package_txn', [], [arg0, arg1], 30_000n);
  if (!result) { console.error('PUBLISH FAILED'); process.exit(1); }
  console.log('\n*** PUBLISH SUCCESS ***');
  console.log(`*** @darbitex = ${MULTISIG} ***`);
})();
