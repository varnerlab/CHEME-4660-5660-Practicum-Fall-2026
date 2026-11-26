# Advanced part checks. The track also runs the six Standard part checks.
#
# Functions in this file:
#   check_ewls_update        checks ewls_update on fixed inputs, and that it leaves its input unchanged
#   check_bab_weights        checks bab_weights on fixed inputs
#   check_wheel              checks two moves of wheel_next
#   advanced_public_checks   lists the nine checks with their names in the report
#
# Names used in this file:
#   state     the six sums of the running estimates of one stock
#   weights   the two baskets that bab_weights returns, w_low and w_high (fraction of the basket)
#
# Julia notes: copy(state) makes a separate list with the same entries.

"""
Return whether the estimate update produces the six new sums and preserves its input.

### Arguments

None. The check uses fixed inputs.

### Returns

True when the check passes.

### Method

Compare the student function on fixed inputs with the expected result.

### Course references

Adaptive estimates and portfolio construction.
"""
function check_ewls_update()::Bool
    # Update with market growth 2, stock growth -1, and a weight of one half -
    state = [2.0, 4.0, 6.0, 8.0, 10.0, 12.0];
    before = copy(state);
    updated = ewls_update(state, -1.0, 2.0, 0.5);
    return updated ≈ [2.0, 4.0, 2.0, 8.0, 3.0, 7.0] && state == before;
end

"""
Return whether the betting against beta part weights both baskets by rank.

### Arguments

None. The check uses fixed inputs.

### Returns

True when the check passes.

### Method

Compare the student function on fixed inputs with the expected result.

### Course references

Adaptive estimates and portfolio construction.
"""
function check_bab_weights()::Bool
    # The two lowest betas form the low basket and the two highest the high basket, each weighted by rank -
    weights = bab_weights([0.6, 1.4, 0.9, 1.1]);
    return weights.w_low ≈ [0.75, 0.0, 0.25, 0.0] && weights.w_high ≈ [0.0, 0.75, 0.0, 0.25];
end

"""
Return whether the wheel moves from a put assignment to calls and from a call-away to puts.

### Arguments

None. The check uses fixed inputs.

### Returns

True when the check passes.

### Method

Compare the student function on fixed inputs with the expected result.

### Course references

The wheel: cash-secured puts and covered calls.
"""
function check_wheel()::Bool
    # An assigned put moves the wheel to calls, and shares called away move the wheel back to puts -
    return wheel_next("hold put", true, false, false) == "sell call" &&
        wheel_next("hold call", false, true, false) == "sell put";
end

"""
Return the nine part checks on the Advanced track.

### Arguments

None.

### Returns

A vector of nine check names paired with their functions.

### Method

Append the three Advanced checks to the Standard list.

### Course references

Adaptive estimates and portfolio construction.
"""
function advanced_public_checks()::Vector{Pair{String,Function}}
    # The six Standard checks, then the three Advanced checks -
    checks = standard_public_checks();
    append!(checks, [
        "Exponentially weighted estimates" => check_ewls_update,
        "Betting against beta weights" => check_bab_weights,
        "Wheel state" => check_wheel,
    ]);
    return checks;
end
