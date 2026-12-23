
 // SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

contract DEX is ReentrancyGuard {

    // Custom errors
    error DexAlreadyInitialized();
    error TokenTransferFailed();
    error InvalidEthAmount();
    error InvalidTokenAmount();
    error InsufficientTokenBalance(uint256 available, uint256 required);
    error InsufficientTokenAllowance(uint256 available, uint256 required);
    error EthTransferFailed(address to, uint256 amount);
    error InsufficientLiquidity(uint256 available, uint256 required);
    error PoolNotInitialized();
    error InvalidLiquidityAmount();
    error ZeroOutput();

    // State variables
    IERC20 public immutable token;
    uint256 public totalLiquidity;
    mapping(address => uint256) public liquidity;

    // Events
    event EthToTokenSwap(
        address swapper,
        uint256 tokenOutput,
        uint256 ethInput
    );

    event TokenToEthSwap(
        address swapper,
        uint256 tokensInput,
        uint256 ethOutput
    );

    event LiquidityProvided(
        address liquidityProvider,
        uint256 liquidityMinted,
        uint256 ethInput,
        uint256 tokensInput
    );

    event LiquidityRemoved(
        address liquidityRemover,
        uint256 liquidityWithdrawn,
        uint256 tokensOutput,
        uint256 ethOutput
    );

    constructor(address tokenAddr) {
        token = IERC20(tokenAddr);
    }

    // Checkpoint 2: Initialize liquidity pool
    function init(uint256 tokens)
        public payable nonReentrant
        returns (uint256 initialLiquidity)
    {
        if (totalLiquidity != 0) revert DexAlreadyInitialized();
        if (msg.value == 0) revert InvalidEthAmount();
        if (tokens == 0) revert InvalidTokenAmount();

        initialLiquidity = address(this).balance;

        totalLiquidity = initialLiquidity;
        liquidity[msg.sender] = initialLiquidity;

        _pullTokens(tokens);
    }

    // Checkpoint 3: AMM pricing with 0.3% fee
    function price(
        uint256 xInput,
        uint256 xReserves,
        uint256 yReserves
    ) public pure returns (uint256 yOutput) {
        uint256 adjustedInput = xInput * 997;

        return (adjustedInput * yReserves)
            / (xReserves * 1000 + adjustedInput);
    }

    function getLiquidity(address lp)
        public view returns (uint256 lpLiquidity)
    {
        return liquidity[lp];
    }

    // Checkpoint 4: Swap ETH to BAL
    function ethToToken()
        public payable nonReentrant
        returns (uint256 tokenOutput)
    {
        if (msg.value == 0) revert InvalidEthAmount();
        if (totalLiquidity == 0) revert PoolNotInitialized();

        uint256 reserveETH = address(this).balance - msg.value;
        uint256 reserveBAL = token.balanceOf(address(this));

        tokenOutput = price(msg.value, reserveETH, reserveBAL);
        if (tokenOutput == 0) revert ZeroOutput();

        if (!token.transfer(msg.sender, tokenOutput)) {
            revert TokenTransferFailed();
        }

        emit EthToTokenSwap(msg.sender, tokenOutput, msg.value);
    }

    // Checkpoint 4: Swap BAL to ETH
    function tokenToEth(uint256 tokenInput)
        public nonReentrant
        returns (uint256 ethOutput)
    {
        if (tokenInput == 0) revert InvalidTokenAmount();
        if (totalLiquidity == 0) revert PoolNotInitialized();

        ethOutput = price(
            tokenInput,
            token.balanceOf(address(this)),
            address(this).balance
        );

        if (ethOutput == 0) revert ZeroOutput();

        _pullTokens(tokenInput);
        _sendETH(ethOutput);

        emit TokenToEthSwap(msg.sender, tokenInput, ethOutput);
    }

    // Checkpoint 5: Add liquidity
    function deposit()
        public payable nonReentrant
        returns (uint256 tokensDeposited)
    {
        if (msg.value == 0) revert InvalidEthAmount();
        if (totalLiquidity == 0) revert PoolNotInitialized();

        uint256 reserveETH = address(this).balance - msg.value;
        uint256 reserveBAL = token.balanceOf(address(this));

        tokensDeposited = msg.value * reserveBAL / reserveETH + 1;

        uint256 lpMinted = msg.value * totalLiquidity / reserveETH;
        if (lpMinted == 0) revert InvalidLiquidityAmount();

        liquidity[msg.sender] += lpMinted;
        totalLiquidity += lpMinted;

        _pullTokens(tokensDeposited);

        emit LiquidityProvided(
            msg.sender,
            lpMinted,
            msg.value,
            tokensDeposited
        );
    }

    // Checkpoint 5: Remove liquidity
    function withdraw(uint256 amount)
        public nonReentrant
        returns (uint256 ethAmount, uint256 tokenAmount)
    {
        if (amount == 0) revert InvalidLiquidityAmount();

        uint256 available = liquidity[msg.sender];

        if (available < amount) {
            revert InsufficientLiquidity(available, amount);
        }

        ethAmount = amount * address(this).balance / totalLiquidity;

        tokenAmount = amount
            * token.balanceOf(address(this))
            / totalLiquidity;

        liquidity[msg.sender] -= amount;
        totalLiquidity -= amount;

        if (!token.transfer(msg.sender, tokenAmount)) {
            revert TokenTransferFailed();
        }

        _sendETH(ethAmount);

        emit LiquidityRemoved(
            msg.sender,
            amount,
            tokenAmount,
            ethAmount
        );
    }

    // Internal helper: Transfer BAL into the pool
    function _pullTokens(uint256 amount) private {
        uint256 balance = token.balanceOf(msg.sender);

        if (balance < amount) {
            revert InsufficientTokenBalance(balance, amount);
        }

        uint256 allowance = token.allowance(msg.sender, address(this));

        if (allowance < amount) {
            revert InsufficientTokenAllowance(allowance, amount);
        }

        if (!token.transferFrom(msg.sender, address(this), amount)) {
            revert TokenTransferFailed();
        }
    }

    // Internal helper: Transfer ETH to the user
    function _sendETH(uint256 amount) private {
        (bool success, ) = payable(msg.sender).call{value: amount}("");

        if (!success) {
            revert EthTransferFailed(msg.sender, amount);
        }
    }
}
