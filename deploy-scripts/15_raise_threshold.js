// Raise publisher multisig threshold 1/5 → 3/5 (final mainnet SOP step).
// Per feedback_mainnet_deploy_sop.md: 1/5 → publish → smoke → freeze immutable → 3/5.
// We skip immutable (forced compatible by SupraFramework dep), skip smoke per user instruction.

const { SupraClient, SupraAccount, BCS, TxnBuilderTypes } = require('supra-l1-sdk');

const RPC = 'https://rpc-mainnet.supra.com';
const KEY = process.env.DEPLOYER_KEY;
const MULTISIG = '0x7599baa7163c9a7ed764979c14ea4731180cae919adec75af4a4f44975117807';
const NEW_THRESHOLD = 3n;

async function pollTx(c, sender, hash) {
  for (let i = 0; i < 25; i++) {
    await new Promise(r => setTimeout(r, 3000));
    try { const d = await c.getTransactionDetail(sender.address(), hash); if (d && d.status !== 'Pending') return d; } catch {}
  }
  return null;
}

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  console.log(`sender: ${sender.address().toString()}`);

  // Build inner payload: 0x1::multisig_account::update_signatures_required(new_threshold)
  const ef = new TxnBuilderTypes.EntryFunction(
    new TxnBuilderTypes.ModuleId(
      TxnBuilderTypes.AccountAddress.fromHex('0x1'),
      new TxnBuilderTypes.Identifier('multisig_account'),
    ),
    new TxnBuilderTypes.Identifier('update_signatures_required'),
    [],
    [BCS.bcsSerializeUint64(NEW_THRESHOLD)],
  );
  const msTxPayload = new TxnBuilderTypes.MultiSigTransactionPayload(ef);
  const payloadBytes = BCS.bcsToBytes(msTxPayload);
  console.log(`inner payload: ${payloadBytes.length}B`);

  // === propose via create_transaction (full payload variant) ===
  const argMs = (() => {
    const s = new BCS.Serializer();
    TxnBuilderTypes.AccountAddress.fromHex(MULTISIG).serialize(s);
    return s.getBytes();
  })();
  const argPayload = BCS.bcsSerializeBytes(payloadBytes);

  const info1 = await c.getAccountInfo(sender.address());
  const tx1 = await c.createSerializedRawTxObject(
    sender.address(), info1.sequence_number,
    '0x1', 'multisig_account', 'create_transaction', [],
    [argMs, argPayload],
    { maxGas: 5_000n, gasUnitPrice: 100_000n }
  );
  console.log('proposing update_signatures_required(3)...');
  const r1 = await c.sendTxUsingSerializedRawTransaction(sender, tx1,
    { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  const d1 = await pollTx(c, sender, r1.txHash);
  console.log(`  ${d1?.status} gas=${d1?.gasUsed} tx=${r1.txHash}`);

  // === execute via Multisig payload tx ===
  const { HexString } = require('supra-l1-sdk');
  const info2 = await c.getAccountInfo(sender.address());
  const tx2 = c.createSerializedMultisigPayloadRawTxObject(
    sender.address(), info2.sequence_number,
    new HexString(MULTISIG),
    '0x1', 'multisig_account', 'update_signatures_required', [], [BCS.bcsSerializeUint64(NEW_THRESHOLD)],
    { maxGas: 5_000n, gasUnitPrice: 10_000n }
  );
  console.log('executing update_signatures_required(3)...');
  const r2 = await c.sendTxUsingSerializedRawTransaction(sender, tx2,
    { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
  const d2 = await pollTx(c, sender, r2.txHash);
  console.log(`  ${d2?.status} gas=${d2?.gasUsed} tx=${r2.txHash}`);
  if (d2?.status !== 'Success') console.log(`  vm: ${d2?.vm_status}`);

  // verify
  const r3 = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: '0x1::multisig_account::num_signatures_required', type_arguments: [], arguments: [MULTISIG] }),
  });
  console.log(`\nfinal threshold: ${(await r3.json()).result[0]} / 5`);
})();
