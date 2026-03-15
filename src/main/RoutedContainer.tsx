// Copyright (c) 2020 Gonzalo Müller Bravo.
import * as React from 'react'
import { Switch } from 'react-router'
import { BrowserRouter, Route } from 'react-router-dom'

import { GeneralError } from './errors/GeneralError'
import { GlobalErrorCatcher } from './GlobalErrorCatcher'
import { GlobalReducerProvider } from './GlobalReducerProvider'
import { PartyRoom } from './watch_party/PartyRoom'
import { WatchPartyHome } from './watch_party/WatchPartyHome'

export function RoutedContainer(): React.ReactElement {
  return (
    <GlobalErrorCatcher>
      <GlobalReducerProvider>
        <BrowserRouter>
          <Switch>
            <Route path='/error' component={GeneralError}/>
            <Route path='/party/:partyId' component={PartyRoom}/>
            <Route path='/' component={WatchPartyHome}/>
          </Switch>
        </BrowserRouter>
      </GlobalReducerProvider>
    </GlobalErrorCatcher>
  )
}
