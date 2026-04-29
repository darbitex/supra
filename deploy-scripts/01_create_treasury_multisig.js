// Darbitex Supra — create treasury multisig (mirrors Aptos darbitex treasury exactly).
//
// Aptos treasury: 0xdbce89113a975826028236f910668c3ff99c8db8981be6a448caa2f8836f9576 (3/5)
// Owners (same on Supra — ed25519 cross-chain key reuse):
//   1. 0x85d1e4047bde5c02b1915e5677b44ff5a6ba13452184d794da4658a4814efd30  ← creator
//   2. 0x13f0c2edebcb9df033875af75669520994ab08423fe86fa77651cebbc5034a65
//   3. 0xa1189e559d1348be8d55429796fd76bf18001d0a2bd4e9f8b24878adcbd5e84a
//   4. 0xd2e046159d03cc7b4d0657d642a7c1eb7b3c10f55c4dc52fd62fd09957324150
//   5. 0x953a05cf1b86e2f0cfa9bc300559cfcf1f441404bfefeb719a400aa529e01f70
// Threshold: 3 from creation (treasury has no launch-1/5 pattern — never signs deploy).

const { SupraClient, SupraAccount, BCS, TxnBuilderTypes } = require('supra-l1-sdk');

const RPC = 'https://rpc-mainnet.supra.com';
const KEY = process.env.CREATOR_KEY;
if (!KEY) { console.error('CREATOR_KEY env var required (0x85d1e4 ed25519 priv hex)'); process.exit(1); }

const ADDITIONAL_OWNERS = [
  '0x13f0c2edebcb9df033875af75669520994ab08423fe86fa77651cebbc5034a65',
  '0xa1189e559d1348be8d55429796fd76bf18001d0a2bd4e9f8b24878adcbd5e84a',
  '0xd2e046159d03cc7b4d0657d642a7c1eb7b3c10f55c4dc52fd62fd09957324150',
  '0x953a05cf1b86e2f0cfa9bc300559cfcf1f441404bfefeb719a400aa529e01f70',
];
const THRESHOLD = 3n;
const TIMEOUT_DURATION = 86400n;

(async () => {
  const c = await SupraClient.init(RPC);
  const sender = new SupraAccount(Uint8Array.from(Buffer.from(KEY.slice(2), 'hex')));
  const senderAddr = sender.address();
  console.log(`creator: ${senderAddr.toString()}`);

  const info = await c.getAccountInfo(senderAddr);
  console.log(`creator seq: ${info.sequence_number}`);

  const ser0 = new BCS.Serializer();
  ser0.serializeU32AsUleb128(ADDITIONAL_OWNERS.length);
  for (const o of ADDITIONAL_OWNERS) TxnBuilderTypes.AccountAddress.fromHex(o).serialize(ser0);
  const arg0 = ser0.getBytes();
  const arg1 = BCS.bcsSerializeUint64(THRESHOLD);
  const ser2 = new BCS.Serializer(); ser2.serializeU32AsUleb128(0);
  const arg2 = ser2.getBytes();
  const ser3 = new BCS.Serializer(); ser3.serializeU32AsUleb128(0);
  const arg3 = ser3.getBytes();
  const arg4 = BCS.bcsSerializeUint64(TIMEOUT_DURATION);

  const tx = await c.createSerializedRawTxObject(
    senderAddr, info.sequence_number, '0x1', 'multisig_account', 'create_with_owners',
    [], [arg0, arg1, arg2, arg3, arg4], { maxGas: 500000n }
  );

  console.log('\nsubmitting create_with_owners (3/5)...');
  const result = await c.sendTxUsingSerializedRawTransaction(
    sender, tx,
    { enableTransactionWaitAndSimulationArgs: { enableWaitForTransaction: true } }
  );
  console.log(`tx: ${result.txHash}`);

  const detail = await c.getTransactionDetail(senderAddr, result.txHash);
  if (detail) console.log(`status: ${detail.status}, gas: ${detail.gasUsed}, vm: ${detail.vm_status}`);

  const txUrl = `${RPC}/rpc/v3/transactions/${result.txHash}`;
  const r = await fetch(txUrl);
  const txJson = await r.json();
  const evts = txJson?.output?.Move?.events || txJson?.events || [];
  let multisigAddr = null;
  for (const ev of evts) {
    if (ev.type?.includes('CreateMultisigAccount') || ev.type?.includes('multisig_account::Create')) {
      multisigAddr = ev.data?.multisig_account || ev.data?.account || ev.data?.multisig_address;
      console.log(`\n*** TREASURY MULTISIG: ${multisigAddr} ***`);
    }
  }
  if (!multisigAddr) {
    console.log('\nno CreateMultisigAccount event found — full tx events:');
    for (const ev of evts) console.log(`  ${ev.type}: ${JSON.stringify(ev.data)}`);
  }
})();
