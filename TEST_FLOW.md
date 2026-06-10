# Vesting 测试合约 — 流程文档

## 1. 测试架构总览

```
┌──────────────────────────────────────────────────────────────────┐
│                    forge test 入口                                │
└──────────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌──────────────────────────────────────────────────────────────────┐
│  setUp()  每个用例执行前自动运行                                        │
│  ├── 部署 MockERC20("Test Token", "TST", 18)                      │
│  └── 给 owner 铸造 1,000,000 * 10^18 代币                          │
└──────────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌──────────────────────────────────────────────────────────────────┐
│  各测试用例调用 _deployAndFund() 完成部署 + 注资                         │
│  ├── vm.prank(owner) → new Vesting(token, beneficiary, 1M)        │
│  └── vm.prank(owner) → token.transfer(vesting, 1M)                │
└──────────────────────────────────────────────────────────────────┘
                              │
                              ▼
┌──────────────────────────────────────────────────────────────────┐
│  25 个测试用例，分 7 大类执行                                          │
│  ① 构造函数 (3)   ② Cliff期 (3)   ③ 线性释放 (9)                      │
│  ④ release() (5)  ⑤ 边界条件 (3)  ⑥ 权限 (1)   ⑦ 常量 (1)            │
└──────────────────────────────────────────────────────────────────┘
```

---

## 2. setUp() — 测试环境初始化

```
setUp()
│
├─ [1] 部署 MockERC20("Test Token", "TST", 18)
│      └─ 18 位小数，与主流 ERC20 一致
│
└─ [2] token.mint(owner, 1_000_000 * 1e18)
       └─ owner 获得 100 万 TST 代币
       └─ 后续通过 _deployAndFund() 转入 Vesting 合约
```

### 角色定义

```
owner       = makeAddr("beneficiary")    // 项目方，部署合约 + 转入代币
beneficiary = makeAddr("beneficiary")    // 受益人，接收解锁代币
stranger    = makeAddr("stranger")       // 任意第三方
```

### 常量

```
TOTAL_ALLOCATION = 1_000_000 * 1e18     // 100 万代币（18 小数）
MONTH            = 30 days              // 以 30 天计一个月
```

---

## 3. _deployAndFund() — 核心部署辅助函数

被 24/25 个测试用例复用的内部函数：

```
_deployAndFund()
│
├─ [1] vm.prank(owner)                          // 以 owner 身份执行
│      └─ vesting = new Vesting(token, beneficiary, TOTAL_ALLOCATION)
│           │
│           ├─ start = block.timestamp          // Cliff 从此刻开始
│           ├─ token = MockERC20 地址
│           ├─ beneficiary = 受益人地址
│           └─ totalAllocation = 1,000,000 * 10^18
│
└─ [2] vm.prank(owner)
       └─ token.transfer(address(vesting), TOTAL_ALLOCATION)
            │
            └─ assertTrue(success)              // 校验转账成功
            └─ Vesting 合约余额 = 1,000,000 TST
```

**关键点：**
- `vm.prank()` 模拟调用者身份，不消耗真实 Gas
- 部署和注资分两步：先部署合约确定 `start` 时间，后转入代币
- 每次调用都创建**全新的** `vesting` 实例，确保测试隔离

---

## 4. 测试分类与流程

### 4.1 构造函数测试（3 个）

```
test_Constructor_SetsCorrectParameters()
│
├─ 记录 deployTime = block.timestamp
├─ vm.prank(owner) → new Vesting(token, beneficiary, TOTAL_ALLOCATION)
│
└─ assertEq 验证 6 项：
     ├─ vesting.token()        == address(token)
     ├─ vesting.beneficiary()  == beneficiary
     ├─ vesting.start()        == deployTime
     ├─ vesting.totalAllocation() == TOTAL_ALLOCATION
     ├─ vesting.released()     == 0
     └─ vesting.owner()        == owner

────────────────────────────────

test_Constructor_RevertsZeroToken()
│
└─ vm.expectRevert(InvalidToken.selector)
   └─ new Vesting(address(0), beneficiary, TOTAL_ALLOCATION)
      → 回滚 ✓

────────────────────────────────

test_Constructor_RevertsZeroBeneficiary()
│
└─ vm.expectRevert(InvalidBeneficiary.selector)
   └─ new Vesting(token, address(0), TOTAL_ALLOCATION)
      → 回滚 ✓
```

### 4.2 Cliff 期测试（3 个）

```
test_VestedAmount_DuringCliff_ReturnsZero()
│
├─ _deployAndFund()                     → start = T
│
├─ block.timestamp = T                  → assert vestedAmount() == 0
├─ vm.warp(T + 6 * 30 days)            → assert vestedAmount() == 0   ← 第 6 月
├─ vm.warp(T + 11 * 30 days)           → assert vestedAmount() == 0   ← 第 11 月
└─ vm.warp(T + 12 * 30 days)           → assert vestedAmount() == 0   ← Cliff 边界
                                           ↑
                                      恰好 12 个月，下一秒即进入释放期

────────────────────────────────

test_Releasable_DuringCliff_ReturnsZero()
│
├─ _deployAndFund()
├─ vm.warp(T + 6 * 30 days)            → 跳至 Cliff 中期
└─ assertEq(vesting.releasable(), 0)   → 可释放量 = 0

────────────────────────────────

test_Release_DuringCliff_Reverts()
│
├─ _deployAndFund()
├─ vm.warp(T + 6 * 30 days)            → 跳至 Cliff 中期
└─ vm.expectRevert(NoTokensToRelease.selector)
   └─ vesting.release()                 → 回滚 ✓
```

### 4.3 线性释放测试（9 个）

#### 关键节点验证

```
test_VestedAmount_Month13_OneTwentyFourth()
│
├─ _deployAndFund()
├─ vm.warp(T + 13 * 30 days)             → 第 13 月末
│                                           （Cliff 结束后第 1 个月）
└─ assertEq(vestedAmount, TOTAL_ALLOCATION / 24)
   └─ 验证：1/24 代币已归属

────────────────────────────────

test_VestedAmount_Month14_TwoTwentyFourths()
│  └─ vm.warp(T + 14 * 30 days) → assert = 2/24

test_VestedAmount_Month18_HalfVested()
│  └─ vm.warp(T + 18 * 30 days) → assert = 6/24 = 1/4

test_VestedAmount_Month24_HalfVested()
│  └─ vm.warp(T + 24 * 30 days) → assert = 12/24 = 1/2

test_VestedAmount_Month30_PartialVested()
│  └─ vm.warp(T + 30 * 30 days) → assert = 18/24 = 3/4

test_VestedAmount_Month36_FullyVested()
│  └─ vm.warp(T + 36 * 30 days) → assert = 24/24 = TOTAL_ALLOCATION

test_VestedAmount_AfterMonth36_FullyVested()
│  └─ vm.warp(T + 48 * 30 days) → assert = TOTAL_ALLOCATION (上限保护)
```

#### 参数化查询

```
test_VestedAmountAt_SpecificTimestamps()
│
├─ _deployAndFund()
├─ assert vestedAmountAt(uint64(T + 13*30d)) == TOTAL_ALLOCATION / 24
├─ assert vestedAmountAt(uint64(T + 24*30d)) == TOTAL_ALLOCATION / 2
└─ assert vestedAmountAt(uint64(T + 36*30d)) == TOTAL_ALLOCATION
   └─ 验证 vestedAmountAt 对任意时间戳的查询能力
```

#### 全时间线循环验证

```
test_LinearVesting_IncrementsCorrectlyEachMonth()
│
├─ _deployAndFund()
│
└─ for month = 13 → 36:
     ├─ vm.warp(T + month * 30 days)
     ├─ expected = TOTAL_ALLOCATION * (month - 12) / 24
     └─ assertEq(vestedAmount, expected)
        └─ 逐月验证 13→36 共 24 个时间点
           ├─ month 13: 1/24
           ├─ month 14: 2/24
           ├─ ...
           └─ month 36: 24/24
```

### 4.4 release() 释放测试（5 个）

#### 单次释放

```
test_Release_Month13_TransfersOneTwentyFourth()
│
├─ _deployAndFund()
├─ vm.warp(T + 13 * 30 days)                          → 跳至第 13 月
│
├─ 记录快照:
│  ├─ beneficiaryBefore = token.balanceOf(beneficiary)
│  └─ vestingBefore = token.balanceOf(vesting)
│
├─ vm.expectEmit(ERC20Released(token, TOTAL_ALLOCATION/24))   → 预期事件
│
├─ vesting.release()
│
└─ 验证:
   ├─ beneficiary 余额 += TOTAL_ALLOCATION / 24
   ├─ vesting 合约余额  -= TOTAL_ALLOCATION / 24
   ├─ vesting.released() == TOTAL_ALLOCATION / 24
   └─ vesting.releasable() == 0
```

#### 同月重复调用回滚

```
test_Release_CalledTwiceInSameMonth_SecondCallReverts()
│
├─ _deployAndFund()
├─ vm.warp(T + 13 * 30 days)
├─ vesting.release()                                    → 成功
└─ vm.expectRevert(NoTokensToRelease.selector)
   └─ vesting.release()                                 → 回滚
      └─ 原因: released 已等于 vestedAmount，releasable() == 0
```

#### 累计释放（跳过多月一次性领取）

```
test_Release_AccumulatedOverMultipleMonths()
│
├─ _deployAndFund()
├─ vm.warp(T + 15 * 30 days)                            → 直接跳至第 15 月
│  └─ 3 个月 (13,14,15) 的份额已累积
│
├─ assertEq(releasable, 3/24 * TOTAL_ALLOCATION)         → 可释放 3/24
├─ vesting.release()
│
└─ 验证:
   ├─ released == 3/24 * TOTAL_ALLOCATION
   ├─ beneficiary 余额 == 3/24 * TOTAL_ALLOCATION
   └─ releasable() == 0                                 → 释放后归零
```

#### 多次分批释放

```
test_Release_MultiplePartialReleases()
│
├─ _deployAndFund()
│
├─ [第一次释放] vm.warp(T + 15 * 30 days)                → 第 15 月
│  ├─ release()                                         → 释放 3/24
│  └─ assertEq(beneficiary, 3/24)
│
├─ [第二次释放] vm.warp(T + 24 * 30 days)                → 第 24 月（又过了 9 个月）
│  └─ release()                                         → 释放 9/24（增量）
│
└─ 验证:
   ├─ released == 12/24 * TOTAL_ALLOCATION              → 累计 = 一半
   └─ beneficiary 余额 == 12/24 * TOTAL_ALLOCATION
```

#### 全部释放

```
test_Release_FullVestingAfterMonth36()
│
├─ _deployAndFund()
├─ vm.warp(T + 40 * 30 days)                            → 远超 36 月
├─ vesting.release()
│
└─ 验证:
   ├─ beneficiary 收到全部 TOTAL_ALLOCATION
   ├─ released == TOTAL_ALLOCATION
   ├─ releasable() == 0
   └─ vesting 合约余额 == 0                              → 全部清空
```

### 4.5 边界条件测试（3 个）

```
test_Vesting_PartialMonth_ProportionalVesting()
│
├─ _deployAndFund()
├─ vm.warp(T + 13 * 30 days + 15 days)                  → 13.5 个月
│                                                  Cliff 后 45 天
│
├─ expected = TOTAL_ALLOCATION / 16
│  └─ 推导: 45天/720天 = 1/16
│
└─ assertEq(vestedAmount, expected)                      → 非整月按比例

────────────────────────────────

test_Vesting_JustBeforeCliffEnd_Zero()
│
├─ _deployAndFund()
├─ vm.warp(T + 12 * 30 days - 1)                        → Cliff 结束前 1 秒
└─ assertEq(vestedAmount, 0)                             → 仍为 0

────────────────────────────────

test_Vesting_JustAfterCliffEnd_Nonzero()
│
├─ _deployAndFund()
├─ vm.warp(T + 12 * 30 days + 1)                        → Cliff 结束后 1 秒
├─ vested = vestedAmount()
├─ assertGt(vested, 0)                                  → 开始有归属 (>0)
└─ assertLt(vested, TOTAL_ALLOCATION/24/30)              → 但 < 1 天份额

   时间轴（放大 Cliff 边界）:
   ─────────────────────────────────────────────────────────────
   ... T+360d-1s  │  T+360d  │  T+360d+1s  ...
        ^              ^           ^
        │              │           │
    vested = 0    vested = 0   vested > 0  ← 边界在此
   ─────────────────────────────────────────────────────────────
                  ← Cliff 期 →│← 线性释放期 →
```

### 4.6 权限测试（1 个）

```
test_Release_CalledByStranger_Succeeds()
│
├─ _deployAndFund()
├─ vm.warp(T + 15 * 30 days)
├─ expected = 3/24 * TOTAL_ALLOCATION
│
├─ vm.prank(stranger)                                    → 以陌生人身份
│  └─ vesting.release()                                  → 成功 ✓
│
└─ assertEq(beneficiary 余额, expected)
   └─ 代币始终发给 beneficiary 而非调用者
   └─ 设计意图: 任何人都可帮受益人触发释放
```

### 4.7 常量测试（1 个）

```
test_Constants_AreCorrect()
│
├─ _deployAndFund()
├─ assertEq(vesting.CLIFF_DURATION(), 360 days)          → 12 个月
└─ assertEq(vesting.VESTING_DURATION(), 720 days)        → 24 个月
```

---

## 5. Foundry 时间模拟机制

### 5.1 vm.warp() 原理

```
┌─────────────────────────────────────────────────────┐
│  vm.warp(timestamp)                                  │
│                                                      │
│  直接修改 EVM 的 block.timestamp 值                     │
│  效果:                                                │
│  - 不消耗真实时间                                        │
│  - 不影响区块链状态                                       │
│  - 所有后续操作看到的 block.timestamp 均为新值               │
│  - 25 个测试总耗时 < 12ms（模拟了 48 个月的时间跨度）           │
└─────────────────────────────────────────────────────┘
```

### 5.2 时间线总览

```
测试时间线:

T = start (部署时刻)
│
├─ [构造测试]         T
├─ [Cliff 中期]      T + 6M
├─ [Cliff 末期]      T + 11M
├─ [Cliff 边界]      T + 12M - 1s, T + 12M, T + 12M + 1s
├─ [线性释放起点]     T + 13M
├─ [1/4 释放点]      T + 18M
├─ [1/2 释放点]      T + 24M
├─ [3/4 释放点]      T + 30M
├─ [完全释放]         T + 36M
├─ [超额释放]         T + 40M, T + 48M
│
└─ [循环验证]         T + 13M → T + 36M (逐月, 24 个点)
```

---

## 6. vm.prank() 身份模拟

```
vm.prank(addr)
│
├─ 将下一次外部调用的 msg.sender 设置为 addr
├─ 仅影响紧随其后的单次调用
└─ 用于模拟:
   ├─ owner 部署合约
   ├─ owner 转账代币
   └─ stranger 调用 release()
```

---

## 7. 测试执行命令

```bash
# 全部测试 + 详细输出
forge test -vvv

# 按名称筛选单个测试
forge test --match-test test_Release_Month13 -vvv

# 按分类筛选（支持 glob 匹配）
forge test --match-test test_VestedAmount_ -vvv     # 所有归属量测试
forge test --match-test test_Release_ -vvv          # 所有 release 测试
forge test --match-test test_Constructor_ -vvv      # 构造函数测试

# 查看 Gas 用量
forge test --gas-report

# 显示调用栈
forge test -vvvv
```

---

## 8. 覆盖率矩阵

```
                          构造  Cliff  线性释放  release  边界  权限  常量
test_Constructor_*         ███
test_VestedAmount_*              ███   ███████
test_Releasable_*                ███
test_Release_*                   ███            █████
test_LinearVesting_*                    ███████
test_VestedAmountAt_*                   ███
test_Vesting_Partial*                            ███
test_Vesting_Just*                               ███
test_Release_CalledByStranger*                          ███
test_Constants_*                                               ███
─────────────────────────────────────────────────────────────────────
覆盖                       3/3   3/3    9/9    5/5    3/3   1/1   1/1
总覆盖: 25/25 ✅
```
