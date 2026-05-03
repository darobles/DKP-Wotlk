# DKPWarmane Addon Documentation

## Overview
**DKPWarmane** (also known as "WIU Loot") is a comprehensive DKP (Dragon Kill Points) and Loot Management addon for World of Warcraft 3.3.5a (Wrath of the Lich King). It provides officer admin tools and raider read-only interfaces for managing DKP points, bidding on items, soft reserves, and gear tracking.

## Addon Metadata
- **Interface Version**: 30300 (WotLK 3.3.5a)
- **Title**: WipeOut
- **Version**: 1.0.2
- **SavedVariables**: MyDKP_DB
- **Author**: Pinochet based on customwowaddon.com/

---

## Architecture Overview

### Module Structure
The addon follows a modular architecture with clear separation of concerns:

```
DKPWarmane/
├── Core.lua                    # Foundation module (namespace, DB, security)
├── Sync.lua                    # Networking layer (AceComm/AceSerializer)
├── AdminUI.lua                 # Officer admin interface
├── RaiderUI.lua                # Raider read-only interface
├── Bidding.lua                 # Bidding engine (DKP & Roll phases)
├── Import.lua                  # Soft reserve CSV import
├── BiSIndex.lua                # Best-in-Slot index & upgrade detection
├── GearScan.lua                # Gear scanning & cache viewer
├── MinimapButton.lua           # Minap button for quick access
├── Bistooltip_wowtbc_bislists.lua  # Large BiS data file
└── DKPWarmane.toc              # Load order & metadata
```

### Load Order (as defined in .toc)
1. **Libraries** (LibStub, CallbackHandler, AceComm, AceSerializer)
2. **Phase 1**: Core data layer & sync protocol
   - Bistooltip_wowtbc_bislists.lua
   - Core.lua
   - BiSIndex.lua
   - Sync.lua
   - GearScan.lua
   - MinimapButton.lua
3. **Phase 2**: UI modules
   - AdminUI.lua
   - Import.lua
   - Bidding.lua
   - RaiderUI.lua

---

## Core Module (Core.lua)

### Responsibilities
1. **Global Namespace**: `DKPWarmane` table - all modules attach here
2. **Database Initialization**: `MyDKP_DB` SavedVariables structure
3. **Officer Verification**: Security gate for data modifications
4. **DKP Manipulation**: Award, deduct, history logging
5. **Slash Commands**: `/dkpw` command handler
6. **Chat Commands**: `!dkp` command listener for officers

### Key Global Variables
```lua
DKPWarmane.name = "DKPWarmane"
DKPWarmane.version = "1.0.0"
DKPWarmane.prefix = "WDKP"              -- Addon message prefix
DKPWarmane.OFFICER_MAX_RANK = 3        -- Guild rank threshold
DKPWarmane.rosterCache = {}             -- Cached guild roster
DKPWarmane.isOfficer = false           -- Local player officer status
DKPWarmane.initialized = false         -- Addon fully initialized flag
DKPWarmane.debugMode = false           -- Debug logging flag
```

### Database Structure (MyDKP_DB)
```lua
MyDKP_DB = {
    Points = {},           -- ["PlayerName"] = number (current DKP)
    HistoryLog = {},       -- Ordered array of transaction records
    Settings = {
        bossKillDKP = 15,
        onTimeBonus = 10,
        raidEndBonus = 5,
        defaultPrices = {
            Trinket = 200,
            Tier = 100,
            Weapon = 150,
            Other = 50,
        },
        officerMaxRank = 3,
        rollTimer = 15,
        Messages = { ... },  -- Customizable bid messages
    },
    SoftReserves = {},     -- Player -> array of reserved items
    BidHistory = {},      -- Bid session history
    GearCache = {},       -- Player -> gear slot item IDs
}
```

### Security Model
- **Officer Verification**: `DKPWarmane:IsOfficer(name)` checks guild roster cache
- **Sender Validation**: `DKPWarmane:ValidateSender(sender)` called before processing any data-modifying message
- **Raid Leader Override**: Raid leaders are trusted even if not officers
- **Roster Cache**: Built on `GUILD_ROSTER_UPDATE`, refreshed periodically

### DKP Manipulation Functions
```lua
DKPWarmane:AwardDKP(player, amount, reason, officer)
DKPWarmane:DeductDKP(player, amount, reason, officer)
DKPWarmane:AwardRaid(amount, reason)      -- Award to entire raid/party
DKPWarmane:DeductRaid(amount, reason)    -- Deduct from entire raid/party
DKPWarmane:GetDKP(player)                -- Get player's current DKP
DKPWarmane:AddHistory(entry)             -- Log transaction to history
```

### Slash Commands (`/dkpw`)
- `/dkpw` - Toggle main window
- `/dkpw show` - Show main window
- `/dkpw hide` - Hide main window
- `/dkpw check` - Show your current DKP
- `/dkpw status` - Addon status info
- `/dkpw sync` - Request sync from officers
- `/dkpw debug` - Toggle debug messages

### Chat Commands (`!dkp`)
Officers can use in raid/whisper:
```
!dkp PlayerName +100 Boss Kill
!dkp PlayerName -50 Late Penalty
```

---

## Sync Module (Sync.lua)

### Networking Protocol
Powered by **AceComm-3.0** and **AceSerializer-3.0**:
- Automatic message chunking (unlimited length)
- ChatThrottleLib integration (no dropped messages)
- Safe Lua table serialization

### Message Opcodes
| Opcode | Direction | Purpose |
|--------|-----------|---------|
| `REQ_SYNC` | Raider → Officer | Request full database sync |
| `SYNC_POINTS` | Officer → Raider | Send player DKP points |
| `SYNC_HISTORY` | Officer → Raider | Send last 50 history entries |
| `SYNC_RESERVES` | Officer → Raider | Send soft reserves data |
| `RESERVES_SYNC` | Officer Broadcast | Broadcast reserves to raid |
| `SYNC_NOTIFY` | Officer Broadcast | Notify raiders new data available |
| `DKP_UPDATE` | Officer Broadcast | Single player DKP change |
| `BID_START` | Officer Broadcast | Start bidding on item |
| `BID_SUBMIT` | Raider → Officer | Submit bid (whisper) |
| `BID_AWARD` | Officer Broadcast | Announce bid winner |
| `BID_CANCELLED` | Officer Broadcast | Cancel bid session |
| `OFFICER_BID_SYNC` | Officer → Officer | Real-time bid session mirror |
| `SETTINGS_SYNC` | Officer → Officer | Broadcast settings |

### Channel Selection
```lua
DKPWarmane:GetOptimalChannel()  -- Returns "RAID" > "PARTY" > "GUILD"
```

### Multi-Officer Support
- Officers whisper sync data directly to other officers (bypasses broadcast issues)
- `OFFICER_BID_SYNC` provides real-time bid session mirroring
- Settings are synchronized across all officers

---

## Admin UI Module (AdminUI.lua)

### Features
- **Player List**: Scrollable list of all tracked players with DKP totals
- **DKP Controls**: Award/deduct individual players or entire raid
- **Quick Actions**: On-Time Bonus, Boss Kill, Raid End buttons
- **Settings Panel**: Configure default DKP values
- **Reserves Panel**: View/manage soft reserves
- **History Panel**: View transaction history
- **Active Bid Tab**: Manage current bidding session

### Tabs
1. **Players** - Main player list with DKP controls
2. **Settings** - Configure DKP values and messages
3. **Reserves** - View soft reserves list
4. **History** - View transaction history
5. **Active Bid** - Manage current bid session

### Player List Features
- Sort by DKP (descending)
- Filter to show only raid members
- Right-click to delete player from database
- Select player for targeted operations

### Control Panel
- Target player (type or select from list)
- Amount input
- Reason field
- Award/Deduct/Raid Award/Raid Deduct buttons
- Quick action buttons (On-Time, Boss Kill, Raid End)
- Start Bid / Import CSV / Broadcast All buttons

---

## Raider UI Module (RaiderUI.lua)

### Features
- **DKP Display**: Large, prominent current DKP total
- **History Tab**: Personal transaction history
- **Reserves Tab**: View all soft reserves (yours highlighted)
- **Bid UI Tab**: Submit bids on active items

### Tab System
1. **My DKP** - Personal DKP total and history
2. **Reserves** - All soft reserves (your reserves highlighted in gold)
3. **Bid UI** - Submit bids on active items

### Bid UI
- Shows active item and minimum bid
- Displays your current DKP
- Bid input box
- Pass button
- Bid submission whispers to officer

---

## Bidding Module (Bidding.lua)

### Bid Modes
1. **DKP Bidding** - Traditional DKP bidding
   - Raiders whisper DKP amounts to officer
   - Highest bidder wins
   - Open bidding (announces new bids to raid)

2. **Roll Bidding (MS/OS)** - Main Spec / Off Spec rolls
   - Automated roll phases with timers
   - Soft Reserve (SR) → Main Spec (MS) → Off Spec (OS)
   - Auto-transition if no rolls in current phase
   - Highest roll wins

### Bid Session State
```lua
activeBid = {
    itemLink = "...",
    minBid = 50,
    bids = { {name, amount}, ... },
    isSR = false,           -- Soft reserve mode
    isMSOS = false,        -- MS/OS roll mode
    rollPhase = "DKP",     -- Current phase: DKP, SR, MS, OS
    host = "PlayerName",   -- Hosting officer
}
```

### Roll Phase Flow
```
Start Bid → Check Soft Reserves
    ↓
If SR exists → SR Roll Phase (15s timer)
    ↓
If no SR rolls → MS Roll Phase (15s timer)
    ↓
If no MS rolls → OS Roll Phase (15s timer)
    ↓
Award to highest roll
```

### Smart Price Detection
Automatically detects item type and sets appropriate DKP price:
- Tier tokens: 100 DKP
- Trinkets: 200 DKP
- 2H Weapons: 200 DKP
- 1H Weapons: 150 DKP
- Jewelry: 150 DKP
- Armor: 100 DKP
- Other: 50 DKP

### Multi-Officer Bid Sync
- Hosting officer broadcasts bid state via `OFFICER_BID_SYNC`
- Other officers receive real-time bid updates
- Only hosting officer can award the item
- Secondary officers can place bids (whispered to host)

### Quick Start
- **CTRL+SHIFT+Click** on item link to instantly start roll bidding
- Bypasses manual dialog entry

---

## Import Module (Import.lua)

### CSV Import
Imports soft reserves from softres.it CSV format.

### Supported CSV Formats
```
Full: Name,Class,ItemId,ItemName,Note
Simplified: Name,ItemId
```

### Dynamic Header Parsing
Automatically detects column headers for flexible import:
- Maps "name", "raider name" to player name
- Maps "itemid", "item id", "id" to item ID
- Maps "item", "item name" to item name
- Maps "note", "raider note" to notes

### Import Behavior
- Clears existing reserves before import
- Handles duplicate items (increments count)
- Auto-broadcasts updated reserves to raid after import
- Shows import statistics

---

## BiS Index Module (BiSIndex.lua)

### Purpose
Builds a reverse-lookup index from BiS (Best-in-Slot) lists to instantly find which class/spec/phase lists an item as BiS.

### Data Source
- `Bistooltip_wowtbc_bislists.lua` - Large data file with BiS lists
- Organized by: Class → Spec → Phase → Slot → Ranked Items (1-6)

### Index Structure
```lua
BiSIndex = {
    [itemID] = {
        { class = "Death knight", spec = "Frost", phase = "Phase 1", slotName = "Head", rank = 1 },
        ...
    }
}
```

### Functions
```lua
DKPWarmane:GetBiSInfoForItem(itemID)     -- Get BiS entries for item
DKPWarmane:IsItemBiS(itemID)             -- Boolean check
DKPWarmane:FindBiSUpgradeUsers(itemID)   -- Find raiders who need this item
DKPWarmane:AnnounceBiSForItem(itemID, itemLink)  -- Print BiS info to chat
```

### Loot Announcer
When loot window opens and `BiSAnnounce` setting is enabled:
- Scans all items in loot window
- Checks if item is BiS for any raid member
- Announces who needs the item with class colors and spec info

### Test Command
```
/bistest <itemID>
```
Simulates a loot drop and shows BiS information.

---

## Gear Scan Module (GearScan.lua)

### Purpose
Scans raid/party gear and caches it for BiS upgrade detection.

### Scanning Method
- Uses GearScore-style `NotifyInspect` + 2-second delay read
- Queues all raid/party members
- Processes queue with OnUpdate driver
- Skips disconnected or invisible players

### Gear Cache Structure
```lua
MyDKP_DB.GearCache = {
    ["PlayerName"] = {
        [1] = itemID,  -- Head
        [2] = itemID,  -- Neck
        ...
        [19] = itemID, -- Tabard
    }
}
```

### Gear Viewer UI
- Player list (left side) - select player to view
- Item slots (right side) - shows equipped gear with tooltips
- Clear All / Delete Player / Scan Group buttons
- Tooltip support for item links

### Trigger
- **Shift+Click** on minimap button to scan group gear

---

## Minimap Button Module (MinimapButton.lua)

### Features
- Draggable minimap icon (gold coin)
- Left-click: Toggle main window
- Shift+Click: Scan group gear
- Right-click: Quick status (DKP, mode)
- Drag: Reposition around minimap

### Positioning
- Orbits around minimap at configurable radius (80px)
- Angle saved to `MyDKP_DB.minimapAngle`
- Calculated using trigonometry from cursor position

### Tooltip
Shows:
- Addon name
- Your current DKP
- Mode (Officer/Raider)
- Click instructions

---

## Data Flow Diagrams

### DKP Award Flow
```
Officer types /dkpw or uses UI
    ↓
Core.lua: AwardDKP()
    ↓
Update MyDKP_DB.Points[player]
    ↓
Add entry to MyDKP_DB.HistoryLog
    ↓
Sync.lua: BroadcastDKPUpdate()
    ↓
Send DKP_UPDATE to RAID/PARTY
    ↓
Whisper to all officers (bypass broadcast issues)
    ↓
All clients receive and update local DB
    ↓
Refresh UI (AdminUI & RaiderUI)
```

### Bid Session Flow (DKP Mode)
```
Officer: Start Bid (itemLink, minBid)
    ↓
Bidding.lua: StartBid()
    ↓
Send BID_START to RAID
    ↓
Send BID_START whisper to officers
    ↓
Raiders see bid popup (RaiderUI)
    ↓
Raiders submit bids (whisper BID_SUBMIT)
    ↓
Officer receives bids, updates activeBid
    ↓
OFFICER_BID_SYNC to other officers
    ↓
Officer: Award to winner
    ↓
Deduct DKP from winner
    ↓
Send BID_AWARD to RAID
    ↓
Add to BidHistory
    ↓
Close session
```

### Bid Session Flow (Roll Mode)
```
Officer: Start Bid (itemLink, mode="ROLL")
    ↓
Check for Soft Reserves
    ↓
If SR exists → Start SR Roll Phase
    ↓
Send roll announcement to RAID
    ↓
Start 15-second timer
    ↓
Listen for /roll in CHAT_MSG_SYSTEM
    ↓
Capture rolls, update bid list
    ↓
Timer expires
    ↓
If no rolls → Auto-transition to MS
    ↓
If rolls → Close SR phase
    ↓
Start MS Roll Phase (repeat)
    ↓
Start OS Roll Phase (repeat)
    ↓
Officer: Award to highest roll
    ↓
Log to history (0 DKP cost)
    ↓
Send BID_AWARD to RAID
```

### Sync Flow
```
Raider logs in
    ↓
Core.lua: RequestSync() (3-second delay)
    ↓
Send REQ_SYNC to RAID
    ↓
Officer receives REQ_SYNC
    ↓
Officer: SendFullSync(targetName)
    ↓
Send SYNC_POINTS (whisper)
    ↓
Send SYNC_HISTORY (whisper, last 50)
    ↓
Send SYNC_RESERVES (whisper)
    ↓
Raider receives all messages
    ↓
Updates local MyDKP_DB
    ↓
Refresh UI
```

---

## Security Considerations

### Officer Verification
- All data-modifying operations require officer validation
- Guild roster cache used for rank verification
- Raid leader override for trusted raid leaders
- Sender validation on all incoming addon messages

### Anti-Spoofing
- `ValidateSender()` checks sender's guild rank
- Messages from non-officers are silently dropped
- Realm suffixes stripped for comparison

### Multi-Officer Sync
- Officers whisper directly to each other (bypass broadcast issues)
- Only hosting officer can award items in bid sessions
- Settings synchronized across all officers

---

## Configuration

### Settings (MyDKP_DB.Settings)
```lua
MyDKP_DB.Settings = {
    bossKillDKP = 15,        -- DKP for boss kills
    onTimeBonus = 10,        -- DKP for on-time bonus
    raidEndBonus = 5,        -- DKP for raid end bonus
    officerMaxRank = 3,      -- Guild rank threshold for officers
    rollTimer = 15,          -- Duration of roll phases (seconds)
    autoPhaseDelay = 3,       -- Delay before auto-transition (seconds)
    BiSAnnounce = false,     -- Enable BiS loot announcer
    defaultPrices = {         -- Item category DKP prices
        Trinket = 200,
        Tier = 100,
        Weapon = 150,
        Other = 50,
    },
    Messages = {             -- Customizable bid messages
        msgBidStart = "{item} is up for bid! Min bid: {minBid} DKP.",
        msgSRStart = "Please /roll for {item} (Soft Reserve)!",
        msgMSStart = "Please /roll for {item} (Main Spec)!",
        msgOSStart = "Please /roll for {item} (Off Spec)!",
        msgSRClosed = "Soft Reserve rolls CLOSED for {item}!",
        msgMSClosed = "Main Spec rolls CLOSED for {item}!",
        msgOSClosed = "Off Spec rolls CLOSED for {item}!",
        msgCountdown = "You have {timer} seconds to roll!",
        msgWinner = "{winner} has won {item} for {amount}!",
        msgMissingSR = "Missing Soft Reserves: {names}",
    },
}
```

---

## Event Handling

### Core Events (Core.lua)
- `ADDON_LOADED` - Initialize database
- `GUILD_ROSTER_UPDATE` - Refresh roster cache, check officer status
- `PLAYER_GUILD_UPDATE` - Refresh on guild join/leave
- `CHAT_MSG_RAID` - Listen for !dkp commands
- `CHAT_MSG_RAID_LEADER` - Listen for !dkp commands
- `CHAT_MSG_WHISPER` - Listen for !dkp commands
- `PLAYER_ENTERING_WORLD` - Request guild roster

### Bidding Events (Bidding.lua)
- `CHAT_MSG_SYSTEM` - Capture /roll results

### BiS Events (BiSIndex.lua)
- `LOOT_OPENED` - Auto-announce BiS upgrades
- `PLAYER_ENTERING_WORLD` - Build BiS index after login

### Gear Scan Events (GearScan.lua)
- `PLAYER_ENTERING_WORLD` - Initialize GearCache

---

## API Reference

### Core Functions
```lua
DKPWarmane:InitDB()                              -- Initialize database
DKPWarmane:RefreshRoster()                       -- Rebuild guild roster cache
DKPWarmane:IsOfficer(name)                       -- Check if player is officer
DKPWarmane:IsLocalPlayerOfficer()                -- Check if local player is officer
DKPWarmane:ValidateSender(sender)                -- Validate message sender
DKPWarmane:NormalizeName(name)                   -- Normalize player name case
DKPWarmane:AwardDKP(player, amount, reason, officer)
DKPWarmane:DeductDKP(player, amount, reason, officer)
DKPWarmane:AwardRaid(amount, reason)
DKPWarmane:DeductRaid(amount, reason)
DKPWarmane:GetDKP(player)                        -- Get player DKP
DKPWarmane:Print(msg)                            -- Addon-branded print
DKPWarmane:DebugPrint(msg)                       -- Debug-only print
DKPWarmane:FormatTime(timestamp)                 -- Format timestamp
DKPWarmane:GetOptimalChannel()                   -- Get best comm channel
DKPWarmane:GetMissingReservers()                 -- Get players lacking SR
```

### Sync Functions
```lua
DKPWarmane:SendMsg(opcode, data, channel, target, prio)
DKPWarmane:RequestSync()                         -- Request full sync
DKPWarmane:BroadcastDKPUpdate(player, delta, reason)
DKPWarmane:SendFullSync(targetName)              -- Send full DB to player
DKPWarmane:BroadcastFullUpdate()                 -- Broadcast to raid
DKPWarmane:BroadcastSettings()                   -- Broadcast settings
DKPWarmane:WhisperToOfficers(opcode, data)        -- Whisper to all officers
```

### Bidding Functions
```lua
DKPWarmane:ShowBidStartDialog()                  -- Show bid start dialog
DKPWarmane:GetDefaultPriceForItem(itemLink)      -- Smart price detection
DKPWarmane:StartBid(itemLink, minBid, mode)      -- Start bid session
DKPWarmane:OnBidReceived(sender, itemLink, amount) -- Handle incoming bid
DKPWarmane:AwardBidTo(winnerName)                -- Award item to winner
DKPWarmane:CancelBid()                           -- Cancel current bid
DKPWarmane:ShowBidManager()                      -- Show bid manager UI
DKPWarmane:HideBidManager()                      -- Hide bid manager
DKPWarmane:SyncOfficerBid()                      -- Sync bid to other officers
DKPWarmane:SetOfficerBid(data)                   -- Receive officer bid sync
DKPWarmane:ClearOfficerBid()                     -- Clear officer bid
```

### Import Functions
```lua
DKPWarmane:ShowImportFrame()                     -- Show import dialog
DKPWarmane:HideImportFrame()                     -- Hide import dialog
DKPWarmane:ParseCSV(text)                        -- Parse CSV data
DKPWarmane:ParseCSVLine(line, headerMap)         -- Parse single CSV line
DKPWarmane:GetSoftReserves(playerName)           -- Get player's reserves
DKPWarmane:GetReserversForItem(itemId)           -- Get who reserved an item
```

### BiS Functions
```lua
DKPWarmane:GetBiSInfoForItem(itemID)             -- Get BiS entries
DKPWarmane:IsItemBiS(itemID)                     -- Check if BiS
DKPWarmane:FindBiSUpgradeUsers(itemID)           -- Find who needs item
DKPWarmane:AnnounceBiSForItem(itemID, itemLink)  -- Announce BiS info
DKPWarmane:CountTableKeys(t)                     -- Count table keys
```

### Gear Scan Functions
```lua
DKPWarmane:TriggerGearScan()                     -- Start gear scan
DKPWarmane:ShowGearViewer()                      -- Show gear cache viewer
DKPWarmane:UpdateGearViewer()                    -- Update gear viewer
```

---

## Troubleshooting

### Sync Issues
- If sync fails, use `/dkpw sync` to manually request sync
- Officers can use "Broadcast All" button to force update
- Check that you're in the same raid/party as officers

### Bid Issues
- Only hosting officer can award items in bid sessions
- Secondary officers can place bids (whispered to host)
- Check that `OFFICER_BID_SYNC` is being received

### Gear Scan Issues
- Players must be visible for inspection
- Disconnected players are skipped
- Scan takes 2 seconds per player (NotifyInspect delay)

### Officer Status Issues
- Check guild rank in `/who` or guild roster
- Rank threshold is configurable in Settings
- Raid leaders are trusted even if not officers

---

## Development Notes

### WoW 3.3.5a API Differences
- No `C_Timer` - use OnUpdate frames for delays
- No `C_ChatInfo` - use legacy chat APIs
- `GetGuildRosterInfo()` returns different signature than retail
- `GetNumRaidMembers()` and `GetNumPartyMembers()` behave differently

### Performance Considerations
- History log capped at 500 entries to prevent bloat
- BiS index built once on login (delayed 2 seconds)
- Gear scan uses queue system to avoid spamming inspect requests
- AceComm handles message chunking automatically

### Multi-Officer Architecture
- Direct whisper fallback for broadcast issues
- Real-time bid session mirroring
- Settings synchronization
- Hosting officer concept for bid sessions

---

## License
customwowaddon.com/

## Version History
- **1.0.0** - Initial release
