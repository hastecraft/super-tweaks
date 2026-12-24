-- Cancel scan: checks your auctions against the live listings and your rules, and sorts each into
--   * CANCEL_UNDERCUT: behind real supply, and a repost still stays at or above your floor
--   * CANCEL_SPIKE:    the market rose past the threshold above your price, so cancel and repost higher
--   * HOLD_BAIT:       undercut only by a tiny bait listing or one below your floor, so keep it
--   * TOP:             first on the book (nobody ahead)
-- The table shows where each auction stands on the book ("0 ahead", "48 to 110 ahead"), not a guessed sale time.
-- Space cancels one auction per press (CancelAuction needs a key press), with a lock against repeats.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local CS = {}
S.CancelScan = CS

local K = S.Kit
local R = S.Rules

local floor, max = math.floor, math.max

-- Classifies one owned auction against the live sorted listing `entries` (cheapest first).
-- Returns:
--   { verdict = "TOP"|"CANCEL_UNDERCUT"|"CANCEL_SPIKE"|"HOLD_BAIT",
--     aheadMin, aheadMax, totalQ, share, shelf, repostTarget, reason }
function CS.Classify(auction, entries, presetKey)
    if not auction or auction.sold or not entries or #entries == 0 then return nil end
    local myPrice = auction.buyout or auction.bid or 0
    if myPrice <= 0 then return nil end

    -- The same key Judge prices by, so gear whose rule is saved per item level is found (KeyForLink: g:id:lvl).
    local key = (auction.link and S.Prices.KeyForLink and S.Prices.KeyForLink(auction.link))
        or (auction.row and auction.row.key) or auction.itemID
    local metrics = S.Prices.Metrics(key)
    local book = S.Prices.AnalyzeBook(entries, metrics, 0)
    local totalQ = book and book.totalQ or 0

    -- Honest book position range: units strictly cheaper (aheadMin) and units at same price tier (sameTier).
    -- A commodity tier can contain both your units and other sellers': subtract ownedCount rather than skipping e.owned.
    local function otherFree(e)
        if e.account then return 0 end
        local qty = e.quantity or 1
        if e.owned then return max(0, qty - (e.ownedCount or qty)) end
        return max(0, qty - (e.ownedCount or 0))
    end
    local aheadMin, sameTier, cheaperNonOwn = 0, 0, nil
    for i = 1, #entries do
        local e = entries[i]
        local free = otherFree(e)
        if free > 0 and e.price and e.price > 0 then
            if e.price < myPrice then
                aheadMin = aheadMin + free
                cheaperNonOwn = cheaperNonOwn or e.price
            elseif e.price == myPrice then
                sameTier = sameTier + free
            else
                break
            end
        end
    end
    local aheadMax = aheadMin + sameTier
    local share = totalQ > 0 and (aheadMin / totalQ) or 0

    -- Resolve rule floor (item rule -> group rule -> preset)
    -- An owned auction says `isCommodity`; a rule asks for `commodity`. Getting that wrong rounds a material's price
    -- up to whole silver, which reads as a spike that isn't there.
    local ruleItem = { priceKey = key, key = auction.keyString, itemID = auction.itemID,
        commodity = auction.isCommodity }
    local customRaw = R.For(ruleItem)
    -- A rule that names no price says nothing about pricing, so the preset's floor still applies (R.Evaluate).
    if customRaw and not (customRaw.min or customRaw.normal or customRaw.max or customRaw.short) then
        customRaw = nil
    end
    local raw = customRaw or R.PRESETS[presetKey] or R.ActivePreset()
    local minP = raw.min and S.Formula.Price(raw.min, key) or nil
    -- "Never post below" holds a repost up as well, whichever is higher.
    local floors = S.RealmStore("floors")
    local least = floors and (floors[key] or floors[auction.itemID])
    if least and (not minP or least > minP) then minP = least end

    -- Case 1: Nobody is cheaper -> check for market spike ("repost higher" opportunity!)
    if aheadMin == 0 then
        local repostPct = S.db.profile.repostPercent or 0
        if repostPct <= 0 then repostPct = 20 end -- Smart Cancel detects >=20% spikes automatically
        local nextNonOwn
        for i = 1, #entries do
            local e = entries[i]
            if otherFree(e) > 0 and e.price and e.price > myPrice then
                nextNonOwn = e.price
                break
            end
        end
        -- Another seller at exactly your price shares the cheapest spot: the market hasn't risen above you, and
        -- reposting higher would just hand them the sale.
        if sameTier == 0 and nextNonOwn and nextNonOwn > myPrice then
            local target = R.RepostPrice(ruleItem, myPrice, nextNonOwn, repostPct, auction.isCommodity)
            if target and target > myPrice then
                return {
                    verdict = "CANCEL_SPIKE",
                    aheadMin = 0, aheadMax = aheadMax, totalQ = totalQ, share = 0,
                    shelf = book and book.shelf or nextNonOwn,
                    repostTarget = target,
                    reason = "Prices rose. Post it again at " .. K.Money(target) .. " for " .. K.Money(target - myPrice)
                        .. " more.",
                }
            end
        end
        return {
            verdict = "TOP",
            aheadMin = 0, aheadMax = aheadMax, totalQ = totalQ, share = 0,
            shelf = book and book.shelf or myPrice,
            reason = sameTier > 0 and ("Cheapest, with " .. sameTier .. " at the same price") or "Cheapest",
        }
    end

    -- Case 2: units are cheaper, but only bait is. Bait is what AnalyzeBook calls bait: well under the depth shelf.
    -- A seller a copper under you is a real undercut however thin their listing, so the units ahead are counted
    -- again here without the bait among them; the hold is for when nothing but bait is cheaper.
    local shelf = book and book.shelf or cheaperNonOwn
    local ahead = max(S.db.profile.undercutAhead or 0, 0)
    local baitUnder = shelf and shelf * 0.8 or nil
    local realAhead, baitAhead = 0, 0
    if baitUnder then
        for i = 1, #entries do
            local e = entries[i]
            local free = otherFree(e)
            if free > 0 and e.price and e.price > 0 then
                if e.price < myPrice then
                    if e.price < baitUnder then baitAhead = baitAhead + free else realAhead = realAhead + free end
                elseif e.price > myPrice then
                    break
                end
            end
        end
    end
    if shelf and shelf >= myPrice and baitAhead > 0 and realAhead <= ahead then
        return {
            verdict = "HOLD_BAIT",
            aheadMin = aheadMin, aheadMax = aheadMax, totalQ = totalQ, share = share,
            shelf = shelf,
            reason = "Keep it: only " .. baitAhead .. " far under the rest are cheaper",
        }
    end

    if minP and shelf and shelf < minP then
        return {
            verdict = "HOLD_BAIT",
            aheadMin = aheadMin, aheadMax = aheadMax, totalQ = totalQ, share = share,
            shelf = shelf,
            reason = "Keep it: the others are under the minimum (" .. K.Money(minP) .. ")",
        }
    end

    -- Case 3: Genuinely buried behind real supply above our floor -> Cancel & Repost!
    local aheadStr = aheadMax > aheadMin
        and (FormatLargeNumber(aheadMin) .. " to " .. FormatLargeNumber(aheadMax) .. " ahead")
        or (FormatLargeNumber(aheadMin) .. " ahead")
    local pctStr = totalQ > 0 and (", " .. floor(share * 100 + 0.5) .. "% of all listed") or ""
    return {
        verdict = "CANCEL_UNDERCUT",
        aheadMin = aheadMin, aheadMax = aheadMax, totalQ = totalQ, share = share,
        shelf = shelf,
        repostTarget = shelf,
        reason = aheadStr .. pctStr,
    }
end

-- An auction's place on the book, for a table cell.
function CS.PositionText(row)
    if not row or not row.csVerdict then return "" end
    if row.csVerdict == "TOP" then
        return row.csAheadMax and row.csAheadMax > 0 and ("1st, " .. row.csAheadMax .. " tied") or "1st"
    end
    if row.csVerdict == "HOLD_BAIT" then return "Keep" end
    if row.csVerdict == "CANCEL_SPIKE" then
        local curP = row.buyout or row.bid or 0
        return "Repost +" .. K.Money(max(0, (row.csTarget or 0) - curP))
    end
    local a, b = row.csAheadMin or 0, row.csAheadMax or 0
    return (b > a and (FormatLargeNumber(a) .. " to " .. FormatLargeNumber(b)) or FormatLargeNumber(a)) .. " ahead"
end
