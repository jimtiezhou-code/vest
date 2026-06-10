# Vesting 合约 — 设计原理与逻辑文档

## 1. 项目概述

本项目实现了一个基于 Solidity + Foundry 框架的**代币线性释放（Vesting）智能合约**。核心场景为：项目方将 100 万 ERC20 代币锁定在合约中，受益人在 **12 个月 Cliff 期**过后，在接下来的 **24 个月内按月线性解锁**，直至第 36 个月全部释放完毕。

---

## 2. 系统架构

```
┌──────────────┐     transfer(1M)     ┌──────────────────┐     release()     ┌─────────────┐
│    Owner     │ ──────────────────► │  Vesting Contract │ ────────────────► │ Beneficiary │
│  (项目方)     │                      │   (锁仓合约)       │                    │  (受益人)    │
└──────────────┘                      │                   │                    └─────────────┘
                                      │  - token          │
                                      │  - beneficiary    │
                                      │  - start          │
                                      │  - totalAlloc     │
                                      │  - released       │
                                      └──────────────────┘
```

### 文件结构

```
vest/
├── foundry.toml                 # 编译器 & 依赖配置
├── src/
│   ├── Vesting.sol              # 【核心】Vesting 合约
│   └── MockERC20.sol            # 测试用 ERC20 代币
├── test/
│   └── Vesting.t.sol            # 25 个单元测试（含时间模拟）
├── script/
│   └── Deploy.s.sol             # 生产部署脚本
└── lib/
    ├── forge-std/               # Foundry 标准库
    └── openzeppelin-contracts/  # OpenZeppelin v5.6.1
```

### 依赖关系

| 依赖 | 用途 |
|------|------|
| `@openzeppelin/contracts/token/ERC20/IERC20.sol` | ERC20 标准接口 |
| `@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol` | 安全转账（防非标准 ERC20） |
| `@openzeppelin/contracts/access/Ownable.sol` | 合约所有权管理 |

---

## 3. 核心业务逻辑

### 3.1 释放时间线

```
时间轴（从部署开始）
│
├─ 0 ～ 12 个月：Cliff 期（悬崖期）
│  └─ 已归属金额 = 0
│  └─ release() 将回滚（NoTokensToRelease）
│
├─ 12 ～ 36 个月：线性释放期
│  └─ 每月解锁 1/24 总分配量
│  └─ 第 13 个月：1/24 可释放
│  └─ 第 14 个月：2/24 可释放
│  └─ ...
│  └─ 第 36 个月：24/24 = 100% 可释放
│
└─ 36 个月以后：全部已归属
   └─ 已归属金额 = totalAllocation（100%）
```

### 3.2 数学公式

设：
- `T` = 合约部署时间戳 (`start`)
- `C` = Cliff 时长 = 360 天
- `V` = 线性释放时长 = 720 天
- `A` = 总分配量 (`totalAllocation`)
- `t` = 当前时间戳

```
                         ⎧ 0                                    ,  t < T + C
                         ⎪
vestedAmount(t) =        ⎨ A × (t − T − C) / V                  ,  T + C ≤ t < T + C + V
                         ⎪
                         ⎩ A                                    ,  t ≥ T + C + V
```

**关键推导：**

| 时间点 | t − T − C | 公式 | 结果 |
|--------|-----------|------|------|
| 第 12 月末（Cliff 结束） | 0 | A × 0 / V | **0%** |
| 第 13 月末 | 30 天 | A × 30 / 720 | **1/24 ≈ 4.17%** |
| 第 14 月末 | 60 天 | A × 60 / 720 | **2/24 ≈ 8.33%** |
| 第 24 月末 | 360 天 | A × 360 / 720 | **12/24 = 50%** |
| 第 36 月末 | 720 天 | A × 720 / 720 | **24/24 = 100%** |

### 3.3 可释放金额

```
releasable() = vestedAmount(now) − released
```

- `released`：已累计释放的代币数量（每次 `release()` 后递增）
- 调用 `release()` 后，`releasable()` 归零，直到下一个归属周期

---

## 4. 合约设计详解

### 4.1 状态变量

| 变量 | 类型 | 可见性 | 说明 |
|------|------|--------|------|
| `token` | `IERC20` | `public immutable` | 锁定的 ERC20 代币地址，部署后不可变 |
| `beneficiary` | `address` | `public immutable` | 受益人地址，部署后不可变 |
| `start` | `uint64` | `public immutable` | 归属起始时间戳（= 部署时 `block.timestamp`） |
| `totalAllocation` | `uint256` | `public immutable` | 总锁定代币数量 |
| `released` | `uint256` | `public` | 已释放给受益人的代币累计值 |

### 4.2 常量

| 常量 | 值 | 说明 |
|------|-----|------|
| `CLIFF_DURATION` | `360 days`（31,104,000 秒） | 12 个月悬崖期 |
| `VESTING_DURATION` | `720 days`（62,208,000 秒） | 24 个月线性释放期 |

> **注**：Solidity 中以 1 month = 30 days、1 year = 365 days 计算。使用 360/720 天而非自然月，可避免月份天数不同带来的不确定性。

### 4.3 函数接口

#### 写入函数

```
release() → external
```

- **权限**：无限制，任何人都可调用（有益于受益人）
- **前置条件**：`releasable() > 0`，否则回滚 `NoTokensToRelease()`
- **效果**：
  1. 计算当前可释放量
  2. 累加 `released` 状态（Checks-Effects-Interactions 模式）
  3. 触发 `ERC20Released` 事件
  4. 通过 `SafeERC20.safeTransfer` 向受益人转账

#### 查询函数

```
vestedAmount()           → public view returns (uint256)
releasable()             → public view returns (uint256)
vestedAmountAt(uint64)   → public view returns (uint256)
```

- `vestedAmount()` — 基于当前 `block.timestamp` 计算已归属量
- `releasable()` — `vestedAmount(t) − released`
- `vestedAmountAt(timestamp)` — 查询任意历史/未来时间点的归属量（用于前端展示）

### 4.4 事件

```
event ERC20Released(address indexed token, uint256 amount)
```

- 每次 `release()` 成功执行时触发
- 索引 `token` 地址，便于链下按代币过滤

### 4.5 自定义错误

| 错误 | 触发条件 |
|------|----------|
| `NoTokensToRelease()` | `release()` 时无可释放代币 |
| `InvalidBeneficiary()` | 构造时 `beneficiary_` 为 `address(0)` |
| `InvalidToken()` | 构造时 `token_` 为 `address(0)` |

> 使用自定义错误（`error`）而非 `require` 字符串，可节省 Gas（错误选择器仅 4 字节）。

---

## 5. 安全设计

### 5.1 Checks-Effects-Interactions 模式

```solidity
function release() external {
    uint256 releasable_ = releasable();     // [Checks]  计算 + 隐式余额检查
    if (releasable_ == 0) revert ...;       // [Checks]  显式前置条件

    released += releasable_;                // [Effects] 先更新状态

    emit ERC20Released(...);                // [Events]  再发事件
    token.safeTransfer(beneficiary, ...);   // [Interactions] 最后外部调用
}
```

### 5.2 SafeERC20

使用 OpenZeppelin 的 `SafeERC20` 库替代原生 `transfer()`：

- 自动检查返回值（部分 ERC20 不遵循标准，如 USDT 无返回值）
- 在失败时抛出明确错误，而非静默失败

### 5.3 不可变量

核心参数（`token`, `beneficiary`, `start`, `totalAllocation`）均为 `immutable`：

- 部署后无法被任何人（包括 Owner）修改
- 相比 `storage` 变量节省约 20,000 Gas/次读取
- 防止治理攻击：项目方无法事后篡改受益人、代币或归属时间表

### 5.4 时间类型安全

- `start` 使用 `uint64`：Unix 时间戳在 `uint64` 范围内可用到公元 5840 年，远超出合约生命周期
- 常数全部使用 `uint64`，避免内部计算时隐式类型转换产生截断风险

### 5.5 Owner 权限最小化

合约继承 `Ownable` 但未添加任何 `onlyOwner` 修饰的功能。Owner 仅保留 OpenZeppelin `Ownable` 的标准所有权转移能力，无法干预归属逻辑或提取锁定资产。

---

## 6. 测试设计

### 6.1 Foundry 时间模拟

Foundry 的 `vm.warp(timestamp)` cheatcode 允许直接设置区块时间戳，无需等待真实时间流逝：

```solidity
// 跳跃到第 13 个月
vm.warp(start + 13 * 30 days);

// 此时 1/24 的 token 应该已经归属
assertEq(vesting.vestedAmount(), TOTAL_ALLOCATION / 24);
```

### 6.2 测试用例矩阵（25 个）

| 分类 | 测试用例 | 验证点 |
|------|----------|--------|
| **构造函数** | `test_Constructor_SetsCorrectParameters` | 所有状态变量正确赋值 |
| | `test_Constructor_RevertsZeroToken` | 零地址 token 回滚 |
| | `test_Constructor_RevertsZeroBeneficiary` | 零地址 beneficiary 回滚 |
| **Cliff 期** | `test_VestedAmount_DuringCliff_ReturnsZero` | month 0/6/11/12 均为 0 |
| | `test_Releasable_DuringCliff_ReturnsZero` | releasable() 返回 0 |
| | `test_Release_DuringCliff_Reverts` | release() 回滚 |
| **线性释放** | `test_VestedAmount_Month13_OneTwentyFourth` | 第 13 月 = 1/24 |
| | `test_VestedAmount_Month14_TwoTwentyFourths` | 第 14 月 = 2/24 |
| | `test_VestedAmount_Month18_HalfVested` | 第 18 月 = 6/24 = 1/4 |
| | `test_VestedAmount_Month24_HalfVested` | 第 24 月 = 12/24 = 1/2 |
| | `test_VestedAmount_Month30_PartialVested` | 第 30 月 = 18/24 = 3/4 |
| | `test_VestedAmount_Month36_FullyVested` | 第 36 月 = 100% |
| | `test_VestedAmount_AfterMonth36_FullyVested` | 第 48 月 = 100%（上限） |
| | `test_LinearVesting_IncrementsCorrectlyEachMonth` | 循环验证 13→36 每月 |
| | `test_VestedAmountAt_SpecificTimestamps` | vestedAmountAt 参数化查询 |
| **release()** | `test_Release_Month13_TransfersOneTwentyFourth` | 转账金额 + 事件 + 余额 |
| | `test_Release_CalledTwiceInSameMonth_SecondCallReverts` | 同月二次调用回滚 |
| | `test_Release_AccumulatedOverMultipleMonths` | 第 15 月一次性释放 3/24 |
| | `test_Release_MultiplePartialReleases` | 分多次释放、累加正确 |
| | `test_Release_FullVestingAfterMonth36` | 全部释放后合约余额为 0 |
| **边界条件** | `test_Vesting_PartialMonth_ProportionalVesting` | 非整月按比例归属 |
| | `test_Vesting_JustBeforeCliffEnd_Zero` | Cliff 结束前 1 秒 = 0 |
| | `test_Vesting_JustAfterCliffEnd_Nonzero` | Cliff 结束后 1 秒 > 0 |
| **权限** | `test_Release_CalledByStranger_Succeeds` | 任意地址可调用 release() |
| **常量** | `test_Constants_AreCorrect` | CLIFF=360d, VESTING=720d |

### 6.3 测试运行结果

```
Ran 25 tests for test/Vesting.t.sol:VestingTest
[PASS] test_Constants_AreCorrect()
[PASS] test_Constructor_RevertsZeroBeneficiary()
[PASS] test_Constructor_RevertsZeroToken()
[PASS] test_Constructor_SetsCorrectParameters()
[PASS] test_LinearVesting_IncrementsCorrectlyEachMonth()
[PASS] test_Releasable_DuringCliff_ReturnsZero()
[PASS] test_Release_AccumulatedOverMultipleMonths()
[PASS] test_Release_CalledByStranger_Succeeds()
[PASS] test_Release_CalledTwiceInSameMonth_SecondCallReverts()
[PASS] test_Release_DuringCliff_Reverts()
[PASS] test_Release_FullVestingAfterMonth36()
[PASS] test_Release_Month13_TransfersOneTwentyFourth()
[PASS] test_Release_MultiplePartialReleases()
[PASS] test_VestedAmountAt_SpecificTimestamps()
[PASS] test_VestedAmount_AfterMonth36_FullyVested()
[PASS] test_VestedAmount_DuringCliff_ReturnsZero()
[PASS] test_VestedAmount_Month13_OneTwentyFourth()
[PASS] test_VestedAmount_Month14_TwoTwentyFourths()
[PASS] test_VestedAmount_Month18_HalfVested()
[PASS] test_VestedAmount_Month24_HalfVested()
[PASS] test_VestedAmount_Month30_PartialVested()
[PASS] test_VestedAmount_Month36_FullyVested()
[PASS] test_Vesting_JustAfterCliffEnd_Nonzero()
[PASS] test_Vesting_JustBeforeCliffEnd_Zero()
[PASS] test_Vesting_PartialMonth_ProportionalVesting()
Suite result: ok. 25 passed; 0 failed; 0 skipped
```

---

## 7. 部署

### 7.1 部署流程

```
1. 部署 ERC20 代币（或使用已有代币）
2. 部署 Vesting 合约（设定 beneficiary、token、totalAllocation）
3. Owner 将 100 万 ERC20 转入 Vesting 合约地址
4. 合约开始计时，Cliff 倒计时启动
```

### 7.2 部署命令

```bash
# 设置环境变量
export BENEFICIARY=0x...
export TOKEN_ADDRESS=0x...
export TOTAL_ALLOCATION=1000000000000000000000000  # 1M * 10^18

# 执行部署
forge script script/Deploy.s.sol:DeployVesting \
  --rpc-url <RPC_URL> \
  --broadcast \
  --verify
```

### 7.3 部署后验证

部署后必须确认：
1. `vesting.token()` 返回正确的 ERC20 地址
2. `vesting.beneficiary()` 返回正确的受益人地址
3. `vesting.totalAllocation()` 等于转入的金额
4. 合约 ERC20 余额 = `totalAllocation`

---

## 8. Gas 优化

### 8.1 已实施的优化

| 优化项 | 位置 | 原理 | 节省量 |
|--------|------|------|--------|
| `immutable` 变量 | `token`, `beneficiary`, `start`, `totalAllocation` | 值写入合约字节码而非 storage，读取仅需 ~10 gas | 每次 SLOAD 节省 ~100 gas（warm）~2100 gas（cold） |
| `constant` 常量 | `CLIFF_DURATION`, `VESTING_DURATION` | 编译时内联为字面量，零 gas 成本 | — |
| 自定义 `error` | `NoTokensToRelease`, `InvalidBeneficiary`, `InvalidToken` | 回滚时仅返回 4 字节选择器 | 每次回滚节省 ~200 gas（vs `require("string")`） |
| `external` 可见性 | `release()` | 跳过内部调用的参数拷贝路径 | 每次调用节省 ~30 gas（vs `public`） |
| CEI 模式 | `release()` | 先改状态再外部调用，避免重入风险 + 减少不必要的 re-SLOAD | 无直接节省，安全收益 |
| `SafeERC20` | `safeTransfer()` | 仅对转账调用使用 SafeERC20，其余接口不封装 | 最小化字节码膨胀 |

### 8.2 Storage 布局分析

**Ownable 继承链的存储槽分配：**

```
Slot 0:  _owner (address, 20 bytes)    ← 来自 OpenZeppelin Ownable
         [12 bytes 空闲浪费]             ← 因 _owner 是 address，编译器无法自动打包

Slot 1:  released (uint256, 32 bytes)  ← Vesting 合约唯一的状态变量
```

**分析：**

- `_owner`（20 bytes）独占 Slot 0，剩余 12 bytes（96 bits）被浪费
- `released`（uint256）独占 Slot 1
- 如果 `released` 可压缩至 ≤96 bits，编译器可将其自动打包进 Slot 0

### 8.3 可优化项：Storage 槽合并

**方案：** 将 `released` 类型由 `uint256` 改为 `uint96`，使其与 `_owner` 共享 Slot 0。

```
优化前:                        优化后:
┌──────────────────────┐      ┌──────────────────────────────┐
│ Slot 0: _owner (20B) │      │ Slot 0: _owner(20B) │ rel(12B)│
│        [12B 空闲]     │      │  地址占高160位 | released占低96位  │
├──────────────────────┤      ├──────────────────────────────┤
│ Slot 1: released     │      │ Slot 1: (空闲)                │
└──────────────────────┘      └──────────────────────────────┘
```

**数值安全验证：**

```
uint96 最大值 = 79,228,162,514,264,337,593,543,950,335
            ≈ 7.9 × 10²⁸

1,000,000 × 10¹⁸ = 10²⁴ < 7.9 × 10²⁸  ✅ 安全
```

100 万代币（18 小数）仅需 ~80 bits，`uint96` 可容纳约 **790 亿**代币。

**节省估算：**

| 操作 | 优化前 | 优化后 | 节省 |
|------|--------|--------|------|
| 首次 `release()` SSTORE（冷写 `released`） | 22,100 gas | 0 gas（与 `_owner` 同槽，`_owner` 已在构造时写入） | **~20,000 gas** |
| 后续 `release()` SSTORE（热写） | 5,000 gas | 100 gas（同槽热更新） | **~4,900 gas** |
| 每次 SLOAD `released` | 100 gas（独立槽） | 100 gas（同槽） | 0（持平） |

**需要添加的约束：**

```solidity
error AllocationTooLarge();

// 在构造函数中新增：
if (totalAllocation_ > type(uint96).max) revert AllocationTooLarge();
```

### 8.4 可优化项：unchecked 算术

`_vestedAmount()` 的 `else` 分支中，`timestamp - cliffEnd` 已通过前置 `if (timestamp < cliffEnd)` 保证无下溢：

```solidity
// 现状：Solidity 编译器插入隐式下溢检查（~20 gas）
return (totalAllocation * (timestamp - cliffEnd)) / VESTING_DURATION;

// 优化：使用 unchecked 跳过冗余检查
unchecked {
    return (totalAllocation * (timestamp - cliffEnd)) / VESTING_DURATION;
}
```

节省 ~20 gas/次。虽微但零成本，仅在 view 函数中生效（外部 `eth_call` 仍计 gas）。

### 8.5 优化总结

| 优化项 | 难度 | 节省 | 副作用 | 建议 |
|--------|------|------|--------|------|
| Storage 槽合并 (`uint256` → `uint96`) | 低 | 首次 release ~20k gas，后续 ~5k gas | 上限 790 亿代币；需加构造检查 | ✅ 推荐实施 |
| unchecked 算术 | 极低 | ~20 gas/次 | 无 | ✅ 推荐实施 |
| `immutable` + `constant` | — | 已实施 | — | ✅ 已完成 |

---

## 9. 可升级合约分析

### 9.1 当前状态：非可升级（Un-upgradeable）

合约**未实现**任何代理升级模式（UUPS / Transparent Proxy / Beacon Proxy），且**刻意如此设计**。

### 9.2 与代理模式的根本冲突

代理升级模式要求逻辑合约通过 `delegatecall` 在代理的存储上下文中执行，这带来以下冲突：

| 冲突点 | 说明 |
|--------|------|
| `immutable` ≠ Proxy | `immutable` 变量写入实现合约的**字节码**中，而代理的 `delegatecall` 使用代理自身的字节码。结果：代理无法读取实现合约的 `immutable` 值，或读到错误值 |
| `constructor` ≠ Proxy | 代理模式下，构造函数仅在实现合约部署时执行一次，不会在代理的存储上下文中生效。需改用 `initializer()` 函数 |
| 无 `__gap` 存储间隙 | 继承链中缺少 `uint256[50] private __gap`，未来新增变量会直接覆盖已有存储槽 |

### 9.3 为何不应当改为可升级

Vesting 合约的核心信任模型建立在**不可变性**之上：

```
信任 = 规则不可变 × 资产安全

─ 如果合约可升级:
  Owner 可替换逻辑合约 → 变更受益人或释放比例 → 窃取锁定资产
  "12+24 月锁仓"的承诺失去代码层面的保障

─ 如果合约不可升级:
  immutable 参数 + 无 onlyOwner 敏感操作
  受益人对释放规则的信任来自字节码本身
```

| 维度 | 可升级（代理模式） | 不可升级（当前设计） |
|------|-------------------|---------------------|
| 受益人保护 | ⚠️ Owner 可绕过 | ✅ 代码即法律 |
| Gas 开销 | +40%（每次 SLOAD 多 ~100 gas） | 最优 |
| 部署复杂度 | 高（需部署代理 + 实现） | 低（单一合约） |
| 安全审计 | 需审查升级权限 + 存储冲突 | 仅审查业务逻辑 |
| 适用场景 | AMM、借贷协议等需迭代的协议 | **Vesting 锁仓（确定性释放）** |

### 9.4 结论

**当前的非可升级设计是正确的架构决策。**如果未来确实需要可升级能力，需进行以下改造（不推荐）：

```
改造清单（如需升级能力）:
1. immutable → 普通 storage + initializer 赋值
2. constructor → initialize() + Initializable 继承
3. Ownable → OwnableUpgradeable
4. 新增 uint256[50] __gap 存储间隙
5. 继承 UUPSUpgradeable
代价: Gas +40%，信任模型受损
```

---

## 10. 与 OpenZeppelin VestingWallet 的对比

| 维度 | OpenZeppelin VestingWallet | 本合约 Vesting |
|------|---------------------------|----------------|
| 归属模型 | `duration` 统一时长 + 可选 cliff | 明确的 Cliff + 线性两阶段 |
| 数值精度 | 基于总 duration 比例 | 基于线性期 24 个月比例 |
| 语义清晰度 | 通用模型，参数自由组合 | 精确表达"前 12 月锁仓、后 24 月每月 1/24" |
| Owner 功能 | 无 Owner（不可升级） | 继承 Ownable（允许所有权转移） |
| 单一受益人 | ✅ | ✅ |
| 原生 ETH 支持 | ✅ | ❌（仅 ERC20） |

本项目在 OpenZeppelin VestingWallet 的设计思想基础上做了定制化裁剪，使其更贴合"12+24 月固定释放"这一确定性场景。

---

## 11. 运行指南

```bash
# 编译合约
forge build

# 运行全部测试（详细输出）
forge test -vvv

# 运行单个测试
forge test --match-test test_Release_Month13 -vvv

# 查看测试 Gas 报告
forge test --gas-report

# 代码格式化
forge fmt

# 部署（需连接节点）
forge script script/Deploy.s.sol:DeployVesting --rpc-url <URL> --broadcast
```
