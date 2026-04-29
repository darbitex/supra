// Init factory + wrapper via multisig using `create_transaction` (full payload variant).
// Bypasses the hash-mismatch issue we hit with create_transaction_with_hash by storing
// the full payload bytes on-chain. Execute then re-submits matching MultisigPayload tx;
// chain compares stored bytes to submitted bytes byte-for-byte.

const { SupraClient, SupraAccount, BCS, TxnBuilderTypes, HexString } = require('supra-l1-sdk');

const RPC = 'https://rpc-mainnet.supra.com';
const KEY = process.env.DEPLOYER_KEY;
const MULTISIG = '0x7599baa7163c9a7ed764979c14ea4731180cae919adec75af4a4f44975117807';

async function pollTx(c, sender, hash) {
  for (let i = 0; i < 25; i++) {
    await new Promise(r => setTimeout(r, 3000));
    try { const d = await c.getTransactionDetail(sender.address(), hash); if (d && d.status !== 'Pending') return d; } catch {}
  }
  return null;
}

function buildInnerPayloadBytes(modAddrHex, modName, fnName) {
  // MultiSigTransactionPayload(EntryFunction(ModuleId, Identifier, ty_args, args))
  // Ty args = [], args = [] for init_*
  const ef = new TxnBuilderTypes.EntryFunction(
    new TxnBuilderTypes.ModuleId(
      TxnBuilderTypes.AccountAddress.fromHex(modAddrHex),
      new TxnBuilderTypes.Identifier(modName),
    ),
    new TxnBuilderTypes.Identifier(fnName),
    [],
    [],
  );
  const msTxPayload = new TxnBuilderTypes.MultiSigTransactionPayload(ef);
  return BCS.bcsToBytes(msTxPayload);
}

async function proposeViaFullPayload(c, sender, label, payloadBytes) {
  const argMs = (() => {
    const s = new BCS.Serializer();
    TxnBuilderTypes.AccountAddress.fromHex(MULTISIG).serialize(s);
    return s.getBytes();
  })();
  const argPayload = BCS.bcsSerializeBytes(payloadBytes);

  const info = await c.getAccountInfo(sender.address());
  const tx = await c.createSerializedRawTxObject(
    sender.address(), info.sequence_number,
    '0x1', 'multisig_account', 'create_transaction', [],
    [argMs, argPayload],
    { maxGas: 5_000n, gasUnitPrice: 100_000n }
  );
  console.log(`  → [propose-full] ${label}...`);
  let r;
  try {
    r = await c.sendTxUsingSerializedRawTransaction(sender, tx,
      { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  } catch (e) {
    console.error(`    propose ERR: ${e.response?.status} ${JSON.stringify(e.response?.data).slice(0,400)}`);
    return null;
  }
  const d = await pollTx(c, sender, r.txHash);
  console.log(`    ${d?.status} gas=${d?.gasUsed} tx=${r.txHash}`);
  return d?.status === 'Success' ? r.txHash : null;
}

async function executeMultisig(c, sender, label, modAddrHex, modName, fnName, maxGas = 10_000n) {
  const info = await c.getAccountInfo(sender.address());
  const tx = c.createSerializedMultisigPayloadRawTxObject(
    sender.address(), info.sequence_number,
    new HexString(MULTISIG),
    modAddrHex, modName, fnName, [], [],
    { maxGas, gasUnitPrice: 10_000n }
  );
  console.log(`  → [execute] ${label}...`);
  let r;
  try {
    r = await c.sendTxUsingSerializedRawTransaction(sender, tx,
      { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  } catch (e) {
    console.error(`    execute ERR: ${e.response?.status} ${JSON.stringify(e.response?.data).slice(0,400)}`);
    return null;
  }
  const d = await pollTx(c, sender, r.txHash);
  console.log(`    ${d?.status} gas=${d?.gasUsed} tx=${r.txHash}`);
  if (d?.status !== 'Success') console.log(`    vm: ${d?.vm_status}`);
  return d?.status === 'Success';
}

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  console.log(`sender: ${sender.address().toString()}`);

  // ===== init_factory =====
  console.log('\n=== init_factory ===');
  const payloadFactory = buildInnerPayloadBytes(MULTISIG, 'pool_factory', 'init_factory');
  console.log(`  inner payload: ${payloadFactory.length}B`);
  const proposed1 = await proposeViaFullPayload(c, sender, 'init_factory', payloadFactory);
  if (!proposed1) { console.error('PROPOSE init_factory FAILED'); process.exit(1); }
  await executeMultisig(c, sender, 'init_factory', MULTISIG, 'pool_factory', 'init_factory');

  // ===== init_wrapper =====
  console.log('\n=== init_wrapper ===');
  const payloadWrapper = buildInnerPayloadBytes(MULTISIG, 'coin_wrapper', 'init_wrapper');
  const proposed2 = await proposeViaFullPayload(c, sender, 'init_wrapper', payloadWrapper);
  if (!proposed2) { console.error('PROPOSE init_wrapper FAILED'); process.exit(1); }
  await executeMultisig(c, sender, 'init_wrapper', MULTISIG, 'coin_wrapper', 'init_wrapper');

  // Verify
  console.log('\n=== verify ===');
  const fr = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: `${MULTISIG}::pool_factory::get_all_pools`, type_arguments: [], arguments: [] }),
  });
  console.log('factory:', JSON.stringify((await fr.json()).result));
  const wr = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: `${MULTISIG}::coin_wrapper::is_initialized`, type_arguments: [], arguments: [] }),
  });
  console.log('wrapper:', JSON.stringify((await wr.json()).result));
})();
