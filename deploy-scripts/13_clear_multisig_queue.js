// Clear stuck pending multisig transactions by voting NO and execute_rejected_transactions.

const { SupraClient, SupraAccount, BCS, TxnBuilderTypes } = require('supra-l1-sdk');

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

async function viewU64(fn, args) {
  const r = await fetch(`${RPC}/rpc/v1/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ function: fn, type_arguments: [], arguments: args }),
  });
  return BigInt((await r.json()).result[0]);
}

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  console.log(`sender: ${sender.address().toString()}`);

  const nextSeq = await viewU64('0x1::multisig_account::next_sequence_number', [MULTISIG]);
  const lastResolved = await viewU64('0x1::multisig_account::last_resolved_sequence_number', [MULTISIG]);
  console.log(`multisig next_seq=${nextSeq}, last_resolved=${lastResolved}`);

  // Pending range: lastResolved+1 .. nextSeq-1
  for (let seq = lastResolved + 1n; seq < nextSeq; seq++) {
    console.log(`\n--- handling seq ${seq} ---`);

    // Vote NO (flip our previous YES)
    const argMs = (() => {
      const s = new BCS.Serializer();
      TxnBuilderTypes.AccountAddress.fromHex(MULTISIG).serialize(s);
      return s.getBytes();
    })();
    const argSeq = BCS.bcsSerializeUint64(seq);
    const argApprove = BCS.bcsSerializeBool(false);

    const info1 = await c.getAccountInfo(sender.address());
    const tx1 = await c.createSerializedRawTxObject(
      sender.address(), info1.sequence_number,
      '0x1', 'multisig_account', 'vote_transaction', [],
      [argMs, argSeq, argApprove],
      { maxGas: 5_000n, gasUnitPrice: 100_000n }
    );
    console.log(`  voting NO on seq ${seq}...`);
    let r1;
    try {
      r1 = await c.sendTxUsingSerializedRawTransaction(sender, tx1,
        { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
    } catch (e) {
      console.error(`    vote ERR: ${e.response?.status} ${JSON.stringify(e.response?.data).slice(0,200)}`);
      continue;
    }
    const d1 = await pollTx(c, sender, r1.txHash);
    console.log(`    vote ${d1?.status} gas=${d1?.gasUsed} tx=${r1.txHash}`);
  }

  // Now execute_rejected for all pending
  console.log(`\n=== executing rejected ===`);
  for (let i = 0; i < (Number(nextSeq) - Number(lastResolved) - 1); i++) {
    const info = await c.getAccountInfo(sender.address());
    const argMs = (() => {
      const s = new BCS.Serializer();
      TxnBuilderTypes.AccountAddress.fromHex(MULTISIG).serialize(s);
      return s.getBytes();
    })();
    const tx = await c.createSerializedRawTxObject(
      sender.address(), info.sequence_number,
      '0x1', 'multisig_account', 'execute_rejected_transaction', [],
      [argMs],
      { maxGas: 5_000n, gasUnitPrice: 100_000n }
    );
    let r;
    try {
      r = await c.sendTxUsingSerializedRawTransaction(sender, tx,
        { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } });
    } catch (e) { console.error(`  ERR: ${e.response?.status}`); break; }
    const d = await pollTx(c, sender, r.txHash);
    console.log(`  reject-${i} ${d?.status} tx=${r.txHash}`);
    if (d?.status !== 'Success') break;
  }

  const newNext = await viewU64('0x1::multisig_account::next_sequence_number', [MULTISIG]);
  const newResolved = await viewU64('0x1::multisig_account::last_resolved_sequence_number', [MULTISIG]);
  console.log(`\nfinal: next_seq=${newNext}, last_resolved=${newResolved}, pending=${newNext - 1n - newResolved}`);
})();
