// Fund 0x85d1e4 (treasury creator) with SUPRA from 0x0047. Idempotent.
// 0x85d1e4 needs ~1 SUPRA for create_with_owners gas.

const { SupraClient, SupraAccount, BCS, TxnBuilderTypes } = require('supra-l1-sdk');

const RPC = 'https://rpc-mainnet.supra.com';
const KEY = process.env.FUNDER_KEY;
if (!KEY) { console.error('FUNDER_KEY env var required (0x0047 ed25519 priv hex)'); process.exit(1); }

const RECIPIENT = '0x85d1e4047bde5c02b1915e5677b44ff5a6ba13452184d794da4658a4814efd30';
const SUPRA_FA = '0xa';
const FUND_AMOUNT = 200_000_000n;          // 2 SUPRA (8 dec) — enough for ~3-4 create_with_owners
const SKIP_FLOOR = 100_000_000n;           // skip if recipient FA balance >= 1 SUPRA

async function balFA(addr) {
  const r = await fetch(`${RPC}/rpc/v3/view`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      function: '0x1::primary_fungible_store::balance',
      type_arguments: ['0x1::fungible_asset::Metadata'],
      arguments: [addr, SUPRA_FA],
    }),
  });
  const j = await r.json();
  return BigInt(j.result?.[0] ?? '0');
}

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  const senderAddr = sender.address();
  console.log(`funder: ${senderAddr.toString()}`);

  const recipBal = await balFA(RECIPIENT);
  console.log(`recipient ${RECIPIENT.slice(0, 10)}... FA balance: ${recipBal} (${Number(recipBal) / 1e8} SUPRA)`);
  if (recipBal >= SKIP_FLOOR) { console.log(`skip (>= ${SKIP_FLOOR} floor)`); return; }

  const funderBal = await balFA(senderAddr.toString());
  console.log(`funder FA balance: ${funderBal}`);
  if (funderBal < FUND_AMOUNT + 50_000_000n) {
    console.error(`funder underfunded — need ${FUND_AMOUNT + 50_000_000n}, have ${funderBal}`);
    process.exit(1);
  }

  const info = await c.getAccountInfo(senderAddr);
  // 0x1::aptos_account::transfer(to: address, amount: u64) — no type args, handles
  // Coin/FA dispatch internally. Recipient gets SUPRA either way (gas works).
  const ser0 = new BCS.Serializer();
  TxnBuilderTypes.AccountAddress.fromHex(RECIPIENT).serialize(ser0);
  const arg0 = ser0.getBytes();
  const arg1 = BCS.bcsSerializeUint64(FUND_AMOUNT);

  const tx = await c.createSerializedRawTxObject(
    senderAddr, info.sequence_number,
    '0x1', 'supra_account', 'transfer',
    [],
    [arg0, arg1],
    { maxGas: 100000n }
  );

  console.log(`\nfunding ${FUND_AMOUNT} (${Number(FUND_AMOUNT) / 1e8} SUPRA)...`);
  const result = await c.sendTxUsingSerializedRawTransaction(
    sender, tx,
    { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } }
  );
  console.log(`tx: ${result.txHash}`);
  const detail = await c.getTransactionDetail(senderAddr, result.txHash);
  if (detail) console.log(`status: ${detail.status}, gas: ${detail.gasUsed}, vm: ${detail.vm_status}`);

  const newBal = await balFA(RECIPIENT);
  console.log(`recipient new FA balance: ${newBal}`);
})();
