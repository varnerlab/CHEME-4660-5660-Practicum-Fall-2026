# Standard part checks. Each function returns true when its part passes on the supplied inputs.
# The checker calls the functions in the order listed by standard_public_checks.
#
# Functions in this file:
#   check_minimum_variance   checks minimum_variance_weights on fixed inputs
#   check_utility_weights    checks utility_weights on fixed inputs
#   check_covered_call       checks covered_call_order on fixed inputs
#   check_cash_secured_put   checks cash_secured_put_order on fixed inputs
#   check_protective_put     checks protective_put_order on fixed inputs
#   check_vertical_spread    checks vertical_spread_order on fixed inputs
#   standard_public_checks   lists the six checks with their names in the report
#
# Names used in this file:
#   weights   the weights that minimum_variance_weights returns (fraction of the sleeve)
#
# Julia notes: ≈ compares numbers within a tolerance. A tuple of named fields is a NamedTuple.

"""
Return whether the minimum variance part gives the clipped, normalized weights.

### Arguments

None. The check uses fixed inputs.

### Returns

True when the check passes.

### Method

Compare the student function on fixed inputs with the expected result.

### Course references

Portfolio construction and options.
"""
function check_minimum_variance()::Bool
    # This hand calculation clips the third weight to zero and renormalizes the first two -
    weights = minimum_variance_weights([0.2, 1.0, 3.0], [0.05, 0.1, 0.4], 0.18);
    return isapprox(weights, [0.9933656760535624, 0.0066343239464376, 0.0]; atol = 1e-10);
end

"""
Return whether the utility part leaves out the stock with a negative preference weight and splits the sleeve.

### Arguments

None. The check uses fixed inputs.

### Returns

True when the check passes.

### Method

Compare the student function on fixed inputs with the expected result.

### Course references

Portfolio construction and options.
"""
function check_utility_weights()::Bool
    # The stock with a negative preference weight gets the weight 0.0, and the other two stocks share the sleeve -
    return utility_weights([0.5, -0.2, 0.3]) ≈ [0.625, 0.0, 0.375];
end

"""
Return whether the covered call part rounds the strike and uses whole lots.

### Arguments

None. The check uses fixed inputs.

### Returns

True when the check passes.

### Method

Compare the student function on fixed inputs with the expected result.

### Course references

Portfolio construction and options.
"""
function check_covered_call()::Bool
    # 250 shares cover 2 contracts, and the target strike 106.365 rounds up to 107.0 -
    return covered_call_order(250.0, 101.3, 0.05, 1.0) == (contracts = 2, strike = 107.0);
end

"""
Return whether the cash-secured put part sizes the collateral and rounds the strike.

### Arguments

None. The check uses fixed inputs.

### Returns

True when the check passes.

### Method

Compare the student function on fixed inputs with the expected result.

### Course references

Portfolio construction and options.
"""
function check_cash_secured_put()::Bool
    # The target strike 96.235 rounds down to 96.0, and USD 20,000 secures 2 contracts of USD 9,600 -
    return cash_secured_put_order(20_000.0, 101.3, 0.05, 1.0) == (contracts = 2, strike = 96.0);
end

"""
Return whether the protective put part sizes the hedge and rounds the strike.

### Arguments

None. The check uses fixed inputs.

### Returns

True when the check passes.

### Method

Compare the student function on fixed inputs with the expected result.

### Course references

Portfolio construction and options.
"""
function check_protective_put()::Bool
    # A USD 200,000 hedge at β = 1.0 needs 4 contracts at a price of USD 500, and the strike 475.0 is on the grid -
    return protective_put_order(200_000.0, 1.0, 500.0, 0.05, 2.5) == (contracts = 4, strike = 475.0);
end

"""
Return whether the vertical spread part places both strikes on the grid.

### Arguments

None. The check uses fixed inputs.

### Returns

True when the check passes.

### Method

Compare the student function on fixed inputs with the expected result.

### Course references

Portfolio construction and options.
"""
function check_vertical_spread()::Bool
    # A bull call spread on a 2.5 grid and a bull put spread on a 1.0 grid, each with both strikes on its grid -
    return vertical_spread_order(101.3, 0.05, "bull_call", 2.5) ==
        (kind = :call, buy_strike = 102.5, sell_strike = 107.5) &&
        vertical_spread_order(101.3, 0.05, "bull_put", 1.0) ==
        (kind = :put, buy_strike = 96.0, sell_strike = 101.0);
end

"""
Return the six part checks shared by the Standard and Advanced tracks.

### Arguments

None.

### Returns

A vector of six check names paired with their functions.

### Method

List the six Standard functions in the order used by the checker.

### Course references

Portfolio construction and options.
"""
function standard_public_checks()::Vector{Pair{String,Function}}
    # Each pair holds a check name and the function the checker calls -
    return Pair{String,Function}[
        "Minimum variance weights" => check_minimum_variance,
        "Utility weights" => check_utility_weights,
        "Covered call" => check_covered_call,
        "Cash-secured put" => check_cash_secured_put,
        "Protective put" => check_protective_put,
        "Vertical spread" => check_vertical_spread,
    ];
end
