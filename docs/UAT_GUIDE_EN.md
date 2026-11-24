<p align="center"><img src="../public/brand/logo-full.svg" alt="Fi El Tareeq" width="220"></p>

# User Acceptance Testing (UAT) Guide — Fi El Tareeq

This guide is for anyone who will test the app on their own (the doctor, the committee, or any tester). It lists the test scenarios step by step, the expected result of each step, and a column to mark Pass or Fail.

| | |
|---|---|
| **App link** | https://fi-el-tareeq.pages.dev |
| **Version** | 24 Nov 2026 (20% commission, 5 kg max weight) |
| **Language** | Opens in Arabic. Tap **EN** at the top to switch to English |
| **Service area** | Alexandria only (real governorate border) |

> Button names below are the English labels. In Arabic mode, the same buttons are in the same places.

---

## 1) Before you start

- **You need 3 separate sessions**, each with a different account: two phones and a laptop, or a normal browser + an Incognito window + another browser.
  1. **Road Hero** (the student courier)
  2. **Merchant** or **Customer** (the sender)
  3. **Recipient**: no account needed, only opens the tracking link
- **The ops team** does two steps from the team dashboard: **verify the student** and **confirm the payment**. Stay in touch with a team member during the test, or ask for a test team account.
- **No real money in the test**: at the payment step, type any transaction number. The team will confirm it.
- **Data**: use test names and places inside Alexandria. The recipient phone must be 11 digits and start with 01.
- **Location (GPS)**: when the browser asks, choose **Allow**.
- When you finish, tell the team so they can cancel the test orders.

### How to record the result
In each table, write in the **Result** column: ✅ Pass, or ❌ Fail (and write what happened, or send a screenshot).

---

## 2) Main journey: merchant order to delivery

This is the most important scenario. Do it in order.

### S1: Road Hero (student) sign-up

| # | Steps | Expected result | Result |
|---|---|---|---|
| 1.1 | Open the link ← **I'm a university student** ← **Let's go, make me a Road Hero** | Sign-up page opens | |
| 1.2 | Fill in the details and finish sign-up | Student app opens with 4 tabs at the bottom: **Orders, My trip, Money, Me** | |
| 1.3 | **Me** ← upload **ID**, **selfie**, **university card** and a profile photo (any test images) | Images upload and show | |
| 1.4 | **Me** ← **Your daily route** ← set two points on the map (e.g. Smouha ← Faculty of Commerce, Shatby) ← save | A "route saved ✓" message | |
| 1.5 | Go back to **Orders** and tap **Go online** before verification | A message that the account is still under review | |

### S2: Verify the student (ops team)

| # | Steps | Expected result | Result |
|---|---|---|---|
| 2.1 | Team logs in from **Team login** ← **Verification** | The new student shows with the 3 photos | |
| 2.2 | Team verifies the student | Status becomes verified | |
| 2.3 | Student: **Orders** ← **Go online** | Shows "You're live ⚡" with the saved route | |

### S3: Merchant creates an order

| # | Steps | Expected result | Result |
|---|---|---|---|
| 3.1 | Second session: link ← **I run a shop or online page** ← **Register your business** ← finish sign-up | Merchant app opens: **My orders, New order, Shop, Account** | |
| 3.2 | **Shop** ← set the shop location on the map (near the start of the student's route) | Location saved | |
| 3.3 | **New order** ← step 1 (from / to): pickup from the shop, drop-off near the end of the student's route | Delivery price by distance shows, between 25 and 100 EGP, rounded to 5 | |
| 3.4 | Step 2 (who / what / when): recipient name + phone + size + contents + pickup time (e.g. **in 1 hour**) | The size field says **up to 5 kg, fits a backpack** | |
| 3.5 | Step 3 (pay and post): type any transaction number ← post | "Order FT-xxxxx posted ✓", status is awaiting payment | |

### S4: Confirm payment (ops team)

| # | Steps | Expected result | Result |
|---|---|---|---|
| 4.1 | Team dashboard ← **Orders** ← filter **Awaiting payment** | The order shows with the transaction number | |
| 4.2 | Tap **Confirm payment** | "Payment confirmed and order posted" | |

### S5: Student accepts and picks up

| # | Steps | Expected result | Result |
|---|---|---|---|
| 5.1 | Student (online): **Orders** tab | The order shows with the price and the student's net | |
| 5.2 | **Accept order** | The order moves to **My trip** with its steps: pickup, then delivery | |
| 5.3 | Merchant opens the order from **My orders** | Sees the student's photo, name, faculty, rating, and call / WhatsApp buttons | |
| 5.4 | Student: take a photo of the sealed parcel ← **Got the parcel** | "OK, the parcel is with you. Deliver it with the code." | |

### S6: Recipient and delivery code

| # | Steps | Expected result | Result |
|---|---|---|---|
| 6.1 | Merchant: order page ← **Copy link** (tracking link), open it in a third session | **Track your parcel** page, no login, with the parcel status and a 4-digit **delivery code** | |
| 6.2 | Student: type a wrong code ← **Confirm delivery** | "The code is not correct" | |
| 6.3 | Student: type the right code ← **Confirm delivery** | "+XX EGP added to your wallet 🔥" | |
| 6.4 | Recipient: refresh the tracking page | "Your parcel has arrived ✓" and a rating form | |
| 6.5 | Recipient: rate the student ← send | Thank-you message | |

### S7: Money and commission

| # | Steps | Expected result | Result |
|---|---|---|---|
| 7.1 | Student: **Money** tab | Balance went up by the net amount, and it says **net after 20% commission** | |
| 7.2 | Check: delivery price × 80% | Equals the amount added (example: 45 EGP order = 9 EGP commission + 36 EGP to the student) | |
| 7.3 | Merchant: rate the student from the order page | Rating is saved | |

---

## 3) Other scenarios

### S8: Customer sends from any point to any point

| # | Steps | Expected result | Result |
|---|---|---|---|
| 8.1 | Link ← **I want to send something** ← **Sign up and send** | Customer app opens | |
| 8.2 | **New order** ← set pickup and drop-off anywhere in Alexandria ← finish the steps | The order is posted the same way as a merchant order | |

### S9: Student returns an order

| # | Steps | Expected result | Result |
|---|---|---|---|
| 9.1 | Student accepts a new order ← **I can't make it, give it back** ← confirm | Message that it went back to the other Road Heroes, and the order is open again | |

### S10: "On my route" and "Around me now" modes

| # | Steps | Expected result | Result |
|---|---|---|---|
| 10.1 | Student: **Me** ← choose **On my route** | Shows only orders where both pickup and drop-off are near the student's route | |
| 10.2 | Switch to **Around me now** and move the distance slider (0.5 to 5 km) | Shows orders whose pickup is near the student's current location | |

### S11: Team dashboard

| # | Steps | Expected result | Result |
|---|---|---|---|
| 11.1 | **KPIs** | Pilot numbers: orders, deliveries, revenue, median time to accept | |
| 11.2 | **Map** | Orders vs. student routes, and the student's live location during an active order | |
| 11.3 | **Settings** | Platform commission = **20** | |
| 11.4 | **Accounts** ← export | A file that opens in Excel with correct Arabic | |

---

## 4) Safety checks (the app should refuse)

| # | Try | Should happen | Result |
|---|---|---|---|
| 12.1 | Pickup or drop-off outside Alexandria (e.g. Cairo) | "This place is outside Alexandria" | |
| 12.2 | Pickup time less than 15 minutes from now | "Pickup time must be at least 15 minutes from now" | |
| 12.3 | Pickup time more than a week away | "Pickup time must be within a week" | |
| 12.4 | Recipient phone shorter than 11 digits or not starting with 01 | Phone format error | |
| 12.5 | Pickup and drop-off almost in the same place | "Pickup and drop-off are too close" | |
| 12.6 | Student types a wrong delivery code 5 times | Code is locked: contact the ops team | |
| 12.7 | Merchant tries to cancel after the student accepted | "You can't cancel after a Road Hero accepted the order" | |
| 12.8 | A merchant account opens `/admin` | "This page is for the ops team only" | |

---

## 5) Business rules you are testing

| Rule | Value |
|---|---|
| Delivery price | By distance only: 20 EGP + 5 EGP/km for the first 5 km, then lower, rounded to 5 EGP, between **25 and 100 EGP** |
| Platform commission | **20%** of the delivery fee only; the rest goes to the student. The product price is not ours |
| Max weight | **5 kg** (fits a backpack) |
| Payment | Online (InstaPay or wallet). Money is held until delivery with the code. **No cash collection** |
| Pickup time | At least 15 minutes ahead, and within a week |
| Delivery | 4-digit code held by the recipient only; 5 wrong tries lock it |
| Area | Alexandria only |

---

## 6) Known limits (not bugs)

- This is a **web app** (PWA). Live location and new-order alerts work only while the app is open on screen. A native mobile app (Android / iOS) is planned after funding.
- Distance uses a free map routing server. If it is down, the app uses straight line × 1.3.
- After an update, you may need to close and reopen the app to get the new version.

---

## 7) Result summary

| | |
|---|---|
| Tester name | |
| Date | |
| Device and browser | |
| Scenarios passed | ___ of 12 |
| Notes | |
