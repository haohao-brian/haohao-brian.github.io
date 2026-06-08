---
title: HAKC / CHERI / MTE-PAC 知識心智圖
markmap:
  colorFreezeLevel: 2
  initialExpandLevel: 3
---

# 硬體輔助記憶體安全 / 隔離


## 我們要修hakc的這一個7b73df3 commit
- 前情提要：HAKC是compiler-based的memory safe用於保護heap object pointer，\
linux裡面heap object很大一顆，裡面有很多sub-object pointer，\
可以把heap object先分成兩類parent object 和 child object\
論文並沒有給出很明確的分類定義（目前已知的 parent object很少：net, sk_buff,詳見下面）\
HAKC目前的做法不會去travel 每一個sub-object pointer，travel and pacia signing sub-object的情況\
常常發生（這些pac signing全部都是developer手動插樁的工作，主要處理sub-object）\
可以分成兩種情況（詳見右邊）：
  - (1) 自動插樁：只會處理parent object
  - (2) 手動插樁：需要手動處理child object
- parent object案例：struct net, struct sk_buff（作者有定義出來，但是又把它拿掉了）
- child object案例：例如sk->state，這裡的state就是sk的child object，sk是parent object
- 以下定義我的用詞：\
加密:=pacia sign a single object's pointer and mte-color a object using sizeof(object) \
解密:=autia a object pointer or xpacia a object pointer
- HAKC裡面：加密簡單解密難，加密heap object只要找到所有allocator site, 但是解密要找到所有deref site
  - 因此，如果有child object被加密，情況會非常非常複雜，必須找到所有child object解密的地方，並且手動在c source code 插入check_hakc_data_access或hakc_safe_ptr
  例如：sk->state = 1;必須改成\
  check_hakc_data_access(sk->state) = 1


## 硬體原語 (ARMv8.3+ / 8.5+)
### PAC (Pointer Authentication, v8.3)
- pacia: 用 EL1 key + modifier 簽進指標未用 bit
- autia: 驗章, 錯 → 毒化指標
- FEAT_FPAC: 驗失敗直接 fault (enforce 模式靠它)
- 熵只有十幾 bit → 機率性安全
### MTE (Memory Tagging, v8.5)
- 每 16-byte granule 一個 4-bit tag
- IRG 產 tag / STG 寫 tag / LDG 讀 tag
- LDR/STR 自動比對 (tag check)
- 沒有特殊「帶 check 的 ldr」, 是記憶體存取屬性
- 觸發條件 = TCF + page tagged + 指標帶 tag
### TCF / 控制位
- SCTLR_EL1.TCF: none / sync(Data Abort) / async(只翻 flag)
- TFSR_EL1.TF1 = EL1 fault sticky bit
- MAIR byte1=0xF0 = MT_NORMAL_TAGGED
- ATA(bit43)=EL1 MTE master, TBI1

## HAKC (retrofit, 商用 ARM)
### 定位
- Hardware-ASSISTED Kernel Compartmentalization
- 硬體只驗章/比 tag, 政策+BUG() 是軟體
- 不改指標寬度 / 不改晶片 → 跑現有 ARM
### Modifier
- = (claque_id << 16) | color_mask
- 例 0x20007 = claque 2, color RED|SILVER|GREEN
- claque_id 8-bit, color 4-bit
- SILVER = 0xf0 = 共享/核心色
### sign vs transfer
- hakc_sign_pointer_with_color
  - 不動物件 color, 只簽指標
  - 用於共享物件 (xt_match, xt_target, init_net)
- hakc_transfer_to_clique
  - 換 ownership → recolor 物件
  - !=0xf0 guard: 只轉 SILVER 物件
- 共享要 sign 不要 transfer (transfer 會 recolor → 作廢別人指標)
### nested transfer (Fig 5)
- 機制 = 單層 compartment transition (非 nested)
- save: hakc_transfer_common 存 original claque+color
- restore: 反序 transfer 回去, 狀態放 caller-local struct
- C call stack 天然提供 LIFO → 可巢狀
- 限制
  - 每型別手刻 (socket/sock/net), 子結構手動展開
  - ⚠ !=0xf0 guard 讓同物件第二層 transfer = NO-OP
  - ⚠ recolor 後 restore 也被 guard 擋 → round-trip 壞
  - 與 cadc90d79 CVE 病灶同源
### 共享物件危害
- color ∈ PAC modifier, verify 時重讀
- re-color → 所有舊簽指標(含自己)失效
- 觸發鍵是 re-color, 不是 shared 本身

## CHERI (clean-slate, 需新晶片)
### 指標 = capability (128-bit)
- 64-bit 位址 + 64-bit metadata
- metadata: bounds + perms + otype + flags
- out-of-band tag bit (CPU 維護, 軟體碰不到)
- 亂寫 → tag 自動清 0 → 偽造無效
### 硬規則 (硬體強制)
- Bounds: byte-level, 越界當場 trap
- Monotonicity: 權限只能縮不能擴
- Provenance: 憑空捏造的值 tag=0
- Permissions: load/store/exec 編碼進去
### 定位
- Hardware-ENFORCED (架構自動 trap)
- 需 CHERI 硬體
  - Morello (Arm 實驗 SoC, Neoverse N1)
  - CHERI-RISC-V / CHERIoT
- OS
  - CheriBSD (主力, 最成熟)
  - Morello Linux (downstream fork)
  - mainline Linux ✗ (無板支援+無 capability 感知)

## HAKC vs CHERI 對照
### 哲學
- HAKC retrofit / CHERI clean-slate
### 證明
- HAKC 密碼學簽章 (機率性)
- CHERI 架構 unforgeable tag
### 涵蓋範圍
- 重疊 = compartmentalization
- CHERI 多: 全面記憶體安全 (精確 bounds + 單調性)
- HAKC bounds 粗 (MTE 16-byte), 選擇性插樁
### 部署
- HAKC: 商用 ARMv8.5 晶片 + 重編 kernel(PMCPass)
- CHERI: 實驗矽 + 專用 OS + 專用編譯器
### 精準 framing
- HAKC ≈ 商用晶片上逼近 CHERI 的「隔離」面
- 不是 CHERI 的 capability/memory-safety 全集
- pointer-as-capability 只屬 CHERI
- HAKC = authenticated / signed pointer

## CVE-2016-4997 防禦
### 漏洞
- netfilter compat: target_offset 未驗
- t 指向攻擊者 header → t->u.kernel.target = raw 值
- module_put(...->me) = 任意位址 atomic_dec
- 靜默: 回 EINVAL, 不 crash, KASAN/CFI 抓不到
### 防禦 A — qing-paper-poc (MTE color)
- 忠實論文機制
- 移除 ip_tables access_tok 的 GREEN_CLIQUE
- salt = obtain_cert & access_tok = 0 → BUG()
- 限制
  - 需攻擊者「合作」提供 valid-claque 染色位址
  - 抓不到 raw 0xff (VALID_CLAQUE false)
  - 靠 MTE → op6p 上會塌
### 防禦 B — qing-poccysec (PAC 三層, 更強)
- L1 addr_is_signed gate @ compat_release_entry
  - raw 0xffff... 未簽 → module_put 跳過
- L2 check_hakc_data_access + autia
  - 偽造 PAC → autia fail
- L3 deny unsigned canonical @ check_hakc_access
  - bits[63:48]==0xFFFF 且 >PAGE_SIZE → BUG()
  - ⚠ 假設 PMCPass 全 instrument(不成立)
  - ⚠ 誤殺 ipt_alloc_initial_table → 載不了模組
- 基本上 MTE-independent → op6p 也能 work
- 該怎麼辦: 砍/收斂 L3, 靠 L1+L2 即可擋 CVE

## 實機驗證
### op6p / Cortex-A720 (#94 kernel)
- register 全對, 但 tag storage 沒 init
- 無人呼叫 mte_init_tags (KASAN_HW_TAGS=n)
- STG 不持久 / LDG 永遠 0 → MTE 層 de facto NOP
- 真實防線只剩 PAC autia
- kasan sibling kernel 證 chip OK (boot __memset BUG)
- LDR tag-check overhead ≈ 0 cycle (A520/A720)
### elice / AmpereOne (QEMU cortex-a710)
- QEMU 模擬 tag storage → MTE 真的 work
- color 數學成立 (counter 1000 維持)
- poccysec 三層在這裡驗過

## Compartmentalization → ZKOS
### Stage
- 1 monolithic (Linux)
- 2 + intra-kernel compartment (HAKC, Hecaton)
- 3 microkernel (仍有 ring 0: seL4)
- 4 ZKOS (無 privileged ring, hardware 認 compartment)
### 誠實 framing
- ZKOS 是研究軌跡, 非兩篇 paper 明文目標
- 引 One Giant Leap for Computer Security
- HAKC/CHERI 是奠基技術, 不是 microkernel 對立
